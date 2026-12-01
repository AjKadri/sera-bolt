// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQTest} from "../contracts/testing/PQTest.sol";
import {PQPrecompiles} from "../contracts/PQPrecompiles.sol";
import {OnlyPQ} from "../contracts/PQGuard.sol";
import {CrossVmCheckout} from "../contracts/examples/cross-vm-checkout/original/CrossVmCheckout.sol";
import {CrossVmCheckoutPQ} from "../contracts/examples/cross-vm-checkout/CrossVmCheckoutPQ.sol";

/// Stand-in for the CrossVM bridge: counts receipts, refuses `{"fail":{}}`.
contract FakeBridge {
    uint256 public receipts;

    function executeCrossVMCall(uint8, string calldata, bytes calldata payload) external returns (bytes memory) {
        require(keccak256(payload) != keccak256('{"fail":{}}'), "native refused");
        receipts++;
        return abi.encode(bytes("ok"));
    }
}

/// Retrofit 2: the guard composed with a bridge call.
/// `test_attack_*` fails against the original (SERA_UNGUARDED=true).
contract CrossVmCheckoutTest is PQTest {
    address internal constant BRIDGE = 0x0000000000000000000000000000000000000901;
    bool internal unguarded;
    address internal shop;
    address internal femi = makeAddr("femi");
    address internal attacker = makeAddr("attacker");
    PQKey internal femiKey;
    PQKey internal attackerKey;
    uint256 internal deadline;

    function setUp() public {
        unguarded = vm.envOr("SERA_UNGUARDED", false);
        installPQMocks();
        vm.etch(BRIDGE, address(new FakeBridge()).code);
        femiKey = pqKey("femi-ml-dsa");
        attackerKey = pqKey("attacker-ml-dsa");
        registerPQKey(femi, femiKey);
        registerPQKey(attacker, attackerKey);
        shop = unguarded
            ? address(new CrossVmCheckout("qor1receipts"))
            : address(new CrossVmCheckoutPQ("qor1receipts", femi));
        deadline = block.timestamp + 1 hours;
    }

    function _receipts() internal view returns (uint256) {
        return FakeBridge(BRIDGE).receipts();
    }

    function _sign(PQKey memory key, bool failAfter) internal returns (bytes memory) {
        CrossVmCheckoutPQ s = CrossVmCheckoutPQ(shop);
        return signCall(key, s, femi, s.checkout.selector, keccak256(abi.encode("coffee", failAfter)), 0, deadline);
    }

    function test_attack_orderWithoutOwnersPqSignature() public {
        if (!unguarded) {
            vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        }
        vm.prank(femi); // even the owner's classical key is not enough
        if (unguarded) CrossVmCheckout(shop).checkout("coffee", false);
        else CrossVmCheckoutPQ(shop).checkout("coffee", false, 0, deadline, "");
        assertEq(_receipts(), 0, "a receipt was written without a post-quantum signature");
    }

    function test_attack_attackersOwnKey() public {
        bytes memory sig = unguarded ? bytes("") : _sign(attackerKey, false);
        if (!unguarded) {
            vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        }
        vm.prank(attacker);
        if (unguarded) CrossVmCheckout(shop).checkout("coffee", false);
        else CrossVmCheckoutPQ(shop).checkout("coffee", false, 0, deadline, sig);
        assertEq(_receipts(), 0, "a receipt was written for a stranger");
    }

    function test_ok_signedOrderReachesTheBridgeOnce() public {
        vm.skip(unguarded);
        bytes memory sig = _sign(femiKey, false);
        vm.expectEmit(true, true, false, false, shop);
        emit CrossVmCheckoutPQ.Ordered(1, femi, "", ""); // the signer is the buyer
        vm.prank(attacker); // relayed by a stranger
        CrossVmCheckoutPQ(shop).checkout("coffee", false, 0, deadline, sig);
        assertEq(_receipts(), 1);
        vm.expectRevert(abi.encodeWithSelector(OnlyPQ.PQReplay.selector, femi, 0, 1));
        CrossVmCheckoutPQ(shop).checkout("coffee", false, 0, deadline, sig);
        assertEq(_receipts(), 1);
    }

    function test_ok_failureAfterBridgeCallUndoesBothAndKeepsNonce() public {
        vm.skip(unguarded);
        bytes memory sig = _sign(femiKey, true);
        vm.expectRevert(CrossVmCheckoutPQ.EvmSideFailed.selector);
        CrossVmCheckoutPQ(shop).checkout("coffee", true, 0, deadline, sig);
        assertEq(_receipts(), 0);
        assertEq(CrossVmCheckoutPQ(shop).pqNonce(femi), 0);
    }

    function test_ok_nativeRefusalKeepsNonce() public {
        vm.skip(unguarded);
        CrossVmCheckoutPQ s = CrossVmCheckoutPQ(shop);
        bytes memory sig = signCall(femiKey, s, femi, s.checkoutNativeFails.selector, bytes32(0), 0, deadline);
        vm.expectPartialRevert(CrossVmCheckoutPQ.BridgeCallFailed.selector);
        s.checkoutNativeFails(0, deadline, sig);
        assertEq(s.pqNonce(femi), 0);
        assertEq(s.orders(), 0);
    }
}
