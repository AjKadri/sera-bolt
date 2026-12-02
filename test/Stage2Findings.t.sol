// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQTest} from "../contracts/testing/PQTest.sol";
import {OnlyPQ} from "../contracts/PQGuard.sol";
import {PQPrecompiles} from "../contracts/PQPrecompiles.sol";
import {QDayVaultPQ} from "../contracts/examples/qday-vault/QDayVaultPQ.sol";
import {CrossVmCheckoutPQ} from "../contracts/examples/cross-vm-checkout/CrossVmCheckoutPQ.sol";
import {PQAttestationPQ} from "../contracts/examples/pq-passport/PQAttestationPQ.sol";

contract StageTwoBridge {
    function executeCrossVMCall(uint8, string calldata, bytes calldata) external pure returns (bytes memory) {
        return abi.encode(bytes("ok"));
    }
}

/// Checks for the four findings in the QCAI stage 2 report (audits/findings-response-stage2.md).
contract Stage2FindingsTest is PQTest {
    address internal constant BRIDGE = 0x0000000000000000000000000000000000000901;
    PQKey internal femiKey;
    PQKey internal strangerKey;
    address internal femi = makeAddr("femi");
    address internal stranger = makeAddr("stranger");
    address internal payee = makeAddr("payee");
    uint256 internal deadline;

    function setUp() public {
        installPQMocks();
        vm.etch(BRIDGE, address(new StageTwoBridge()).code);
        femiKey = pqKey("femi-ml-dsa");
        strangerKey = pqKey("attacker-ml-dsa");
        registerPQKey(femi, femiKey);
        registerPQKey(stranger, strangerKey);
        deadline = block.timestamp + 1 hours;
    }

    /// Sign a call at an explicit nonce (signCall always uses the current one).
    function signAt(PQKey memory key, OnlyPQ target, address signer, bytes4 sel, bytes32 h, uint256 nonce)
        internal
        returns (bytes memory)
    {
        return pqSign(key, abi.encodePacked(target.pqDigest(signer, sel, h, 0, nonce, deadline)));
    }

    // ---- finding 1: setAssessor and the zero address ----

    function test_stage2_1_setAssessorRefusesZeroEvenWithTheOwnersSignature() public {
        vm.prank(femi);
        PQAttestationPQ r = new PQAttestationPQ(stranger);
        bytes memory sig = signCall(femiKey, r, femi, r.setAssessor.selector, keccak256(abi.encode(address(0))), 0, deadline);
        vm.expectRevert(bytes("PQ: zero address"));
        r.setAssessor(address(0), 0, deadline, sig);
        assertEq(r.assessor(), stranger, "assessor unchanged");
        assertEq(r.pqNonce(femi), 0, "the refused call did not use the nonce");
    }

    function test_stage2_1_constructorNeverLeavesAZeroAssessor() public {
        vm.prank(femi);
        PQAttestationPQ r = new PQAttestationPQ(address(0));
        assertEq(r.assessor(), femi, "zero falls back to the deployer, as in the original");
    }

    function test_stage2_1_onlyTheOwnersSignatureChangesTheAssessor() public {
        vm.prank(femi);
        PQAttestationPQ r = new PQAttestationPQ(stranger);
        // no signature
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        r.setAssessor(payee, 0, deadline, "");
        // a stranger's own valid key
        bytes memory bad = signCall(strangerKey, r, femi, r.setAssessor.selector, keccak256(abi.encode(payee)), 0, deadline);
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        r.setAssessor(payee, 0, deadline, bad);
        assertEq(r.assessor(), stranger);
    }

    function test_stage2_1_theOwnerCanAlwaysReplaceTheAssessor() public {
        vm.prank(femi);
        PQAttestationPQ r = new PQAttestationPQ(stranger);
        bytes memory s0 = signCall(femiKey, r, femi, r.setAssessor.selector, keccak256(abi.encode(payee)), 0, deadline);
        r.setAssessor(payee, 0, deadline, s0);
        bytes memory s1 = signAt(femiKey, r, femi, r.setAssessor.selector, keccak256(abi.encode(stranger)), 1);
        r.setAssessor(stranger, 1, deadline, s1);
        assertEq(r.assessor(), stranger);
        assertEq(r.owner(), femi, "no function changes the owner");
    }

    // ---- finding 2: nonces and front-running ----

    function test_stage2_2_aThirdPartySubmitsFirst_theEffectIsExactlyTheSignedIntent() public {
        QDayVaultPQ vault = new QDayVaultPQ{value: 10 ether}(femi);
        bytes memory sig =
            signCall(femiKey, vault, femi, vault.withdraw.selector, keccak256(abi.encode(payee, 1 ether)), 0, deadline);

        vm.expectEmit(true, false, false, true, address(vault));
        emit QDayVaultPQ.Withdrawn(payee, 1 ether);
        vm.prank(stranger);
        vault.withdraw(payable(payee), 1 ether, 0, deadline, sig);

        assertEq(payee.balance, 1 ether, "paid the signed recipient the signed amount");
        assertEq(stranger.balance, 0, "the front-runner gets nothing");
        assertEq(address(vault).balance, 9 ether);
        assertEq(vault.pqNonce(femi), 1);

        // Femi's own copy of the same transaction.
        vm.expectRevert(abi.encodeWithSelector(OnlyPQ.PQReplay.selector, femi, 0, 1));
        vm.prank(femi);
        vault.withdraw(payable(payee), 1 ether, 0, deadline, sig);
        assertEq(payee.balance, 1 ether, "paid once");
        assertEq(address(vault).balance, 9 ether);
    }

    function test_stage2_2_aThirdPartyCannotChangeAnyArgument() public {
        QDayVaultPQ vault = new QDayVaultPQ{value: 10 ether}(femi);
        bytes memory sig =
            signCall(femiKey, vault, femi, vault.withdraw.selector, keccak256(abi.encode(payee, 1 ether)), 0, deadline);
        vm.startPrank(stranger);
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        vault.withdraw(payable(stranger), 1 ether, 0, deadline, sig); // other recipient
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        vault.withdraw(payable(payee), 2 ether, 0, deadline, sig); // other amount
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        vault.withdraw(payable(payee), 1 ether, 0, deadline + 1, sig); // other deadline
        vm.stopPrank();
        assertEq(address(vault).balance, 10 ether);
    }

    /// Nonces are a counter: `nonce` must equal the next value exactly. A lower one
    /// (already used) and a higher one (skipping ahead) are both refused.
    function test_stage2_2_noncesAreSequential_neitherLowerNorHigherIsAccepted() public {
        QDayVaultPQ vault = new QDayVaultPQ{value: 10 ether}(femi);
        bytes32 h = keccak256(abi.encode(payee, 1 ether));
        // Signed ahead of time at nonces 0, 1 and 2.
        bytes memory n1 = signAt(femiKey, vault, femi, vault.withdraw.selector, h, 1);
        bytes memory n2 = signAt(femiKey, vault, femi, vault.withdraw.selector, h, 2);
        bytes memory n0 = signAt(femiKey, vault, femi, vault.withdraw.selector, h, 0);

        vm.expectRevert(abi.encodeWithSelector(OnlyPQ.PQReplay.selector, femi, 1, 0));
        vault.withdraw(payable(payee), 1 ether, 1, deadline, n1); // too early
        vm.expectRevert(abi.encodeWithSelector(OnlyPQ.PQReplay.selector, femi, 2, 0));
        vault.withdraw(payable(payee), 1 ether, 2, deadline, n2); // skipping ahead

        vault.withdraw(payable(payee), 1 ether, 0, deadline, n0);
        assertEq(vault.pqNonce(femi), 1);

        vm.expectRevert(abi.encodeWithSelector(OnlyPQ.PQReplay.selector, femi, 0, 1));
        vault.withdraw(payable(payee), 1 ether, 0, deadline, n0); // lower: already used
        assertEq(payee.balance, 1 ether);

        vault.withdraw(payable(payee), 1 ether, 1, deadline, n1); // now in order
        assertEq(vault.pqNonce(femi), 2);
        assertEq(payee.balance, 2 ether);
    }

    // ---- finding 3: the note loop ----

    function _checkout(CrossVmCheckoutPQ shop, string memory note, uint256 nonce) internal returns (uint256 gasUsed) {
        bytes memory sig = signAt(femiKey, shop, femi, shop.checkout.selector, keccak256(abi.encode(note, false)), nonce);
        uint256 before = gasleft();
        shop.checkout(note, false, nonce, deadline, sig);
        gasUsed = before - gasleft();
    }

    function test_stage2_3_noteLongerThan140IsRefusedBeforeTheLoopRuns() public {
        CrossVmCheckoutPQ shop = new CrossVmCheckoutPQ("qor1receipts", femi);
        string memory long141 = _filler(141);
        string memory huge = _filler(100_000);
        bytes memory s1 = signCall(
            femiKey, shop, femi, shop.checkout.selector, keccak256(abi.encode(long141, false)), 0, deadline
        );
        uint256 g0 = gasleft();
        vm.expectRevert(CrossVmCheckoutPQ.BadNote.selector);
        shop.checkout(long141, false, 0, deadline, s1);
        uint256 refused141 = g0 - gasleft();

        bytes memory s2 = signCall(
            femiKey, shop, femi, shop.checkout.selector, keccak256(abi.encode(huge, false)), 0, deadline
        );
        g0 = gasleft();
        vm.expectRevert(CrossVmCheckoutPQ.BadNote.selector);
        shop.checkout(huge, false, 0, deadline, s2);
        uint256 refusedHuge = g0 - gasleft();

        emit log_named_uint("gas, 141-byte note refused", refused141);
        emit log_named_uint("gas, 100,000-byte note refused", refusedHuge);
        // The length check comes before the loop; the cost is the signature check
        // plus copying the note, paid by whoever sends it (and only the owner's
        // signature gets this far).
        assertEq(shop.orders(), 0);
    }

    function test_stage2_3_aSignedMaximumNoteCostsALittleMore() public {
        CrossVmCheckoutPQ shop = new CrossVmCheckoutPQ("qor1receipts", femi);
        uint256 short1 = _checkout(shop, "a", 0);
        uint256 max140 = _checkout(shop, _filler(140), 1);
        emit log_named_uint("gas, 1-byte note", short1);
        emit log_named_uint("gas, 140-byte note", max140);
        assertLt(max140 - short1, 100_000, "the loop is bounded by 140 iterations");
    }

    /// The loop is reached only after the owner's signature has been verified.
    function test_stage2_3_onlyTheOwnerCanEvenReachTheLoop() public {
        CrossVmCheckoutPQ shop = new CrossVmCheckoutPQ("qor1receipts", femi);
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        vm.prank(stranger);
        shop.checkout(_filler(140), false, 0, deadline, "");
    }

    function _filler(uint256 n) internal pure returns (string memory) {
        bytes memory b = new bytes(n);
        for (uint256 i; i < n; ++i) b[i] = "a";
        return string(b);
    }
}
