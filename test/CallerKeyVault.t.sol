// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQTest} from "../contracts/testing/PQTest.sol";
import {PQPrecompiles} from "../contracts/PQPrecompiles.sol";
import {CallerKeyVault} from "../contracts/examples/caller-key-vault/CallerKeyVault.sol";
import {CallerKeyVaultGuarded} from "../contracts/examples/caller-key-vault/CallerKeyVaultGuarded.sol";

/// PRIMARY ROW: post-quantum signatures used unsafely. The attacker needs no
/// stolen key and no window of the guardian's: only their own valid ML-DSA key.
/// `test_attack_*` passes against the guarded vault and fails against the
/// "before" vault (SERA_UNGUARDED=true).
contract CallerKeyVaultTest is PQTest {
    bool internal unguarded;
    address payable internal vault;
    address internal femi = makeAddr("femi");
    address internal attacker = makeAddr("attacker");
    PQKey internal femiKey;
    PQKey internal attackerKey;
    uint256 internal deadline;

    function setUp() public {
        unguarded = vm.envOr("SERA_UNGUARDED", false);
        installPQMocks();
        femiKey = pqKey("femi-ml-dsa");
        attackerKey = pqKey("attacker-ml-dsa");
        registerPQKey(femi, femiKey);
        registerPQKey(attacker, attackerKey); // the attacker's key is perfectly valid
        vault = unguarded
            ? payable(address(new CallerKeyVault{value: 10 ether}(femi)))
            : payable(address(new CallerKeyVaultGuarded{value: 10 ether}(femi)));
        deadline = block.timestamp + 1 hours;
    }

    /// The attacker's signature in the "before" vault's own message format.
    function _beforeFormatSignature(address target) internal returns (bytes memory) {
        bytes memory message = abi.encodePacked(
            "CallerKeyVault:withdraw:v1", block.chainid, target, attacker, uint256(10 ether), uint256(0), deadline
        );
        return pqSign(attackerKey, message);
    }

    function _drain(address target, bytes memory sig) internal {
        vm.prank(attacker);
        CallerKeyVaultGuarded(target).withdraw(
            payable(attacker), 10 ether, 0, deadline, attackerKey.publicKey, sig
        );
    }

    function _expectRefused() internal {
        if (!unguarded) {
            vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        }
    }

    function test_attack_attackersOwnKey_sameCall() public {
        bytes memory sig = _beforeFormatSignature(vault);
        _expectRefused();
        _drain(vault, sig);
        assertEq(vault.balance, 10 ether, "vault drained with the attacker's own key");
    }

    /// The attacker's best attempt: sign exactly what the guarded vault expects.
    function test_attack_attackersOwnKey_signedForThisVault() public {
        bytes memory sig = unguarded
            ? _beforeFormatSignature(vault)
            : signCall(
                attackerKey,
                CallerKeyVaultGuarded(vault),
                femi,
                CallerKeyVaultGuarded.withdraw.selector,
                keccak256(abi.encode(attacker, 10 ether)),
                0,
                deadline
            );
        _expectRefused();
        _drain(vault, sig);
        assertEq(vault.balance, 10 ether, "vault drained with the attacker's own key");
    }

    /// Byte-for-byte the same calldata: drains "before", refused "after".
    function test_ok_identicalCalldata_drainsBeforeRefusedAfter() public {
        CallerKeyVault before = new CallerKeyVault{value: 10 ether}(femi);
        CallerKeyVaultGuarded after_ = new CallerKeyVaultGuarded{value: 10 ether}(femi);
        bytes memory data = abi.encodeCall(
            CallerKeyVault.withdraw,
            (
                payable(attacker),
                10 ether,
                0,
                deadline,
                attackerKey.publicKey,
                _beforeFormatSignature(address(before))
            )
        );
        vm.prank(attacker);
        (bool ok,) = address(before).call(data);
        assertTrue(ok);
        assertEq(address(before).balance, 0);

        vm.prank(attacker);
        (bool ok2, bytes memory ret) = address(after_).call(data);
        assertFalse(ok2);
        assertEq(ret, abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        assertEq(address(after_).balance, 10 ether);
    }

    function test_ok_guardianWithdraws() public {
        vm.skip(unguarded);
        CallerKeyVaultGuarded v = CallerKeyVaultGuarded(vault);
        bytes memory sig = signCall(
            femiKey,
            v,
            femi,
            CallerKeyVaultGuarded.withdraw.selector,
            keccak256(abi.encode(femi, 1 ether)),
            0,
            deadline
        );
        v.withdraw(payable(femi), 1 ether, 0, deadline, "", sig);
        assertEq(femi.balance, 1 ether);
    }
}
