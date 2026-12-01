// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQTest} from "../contracts/testing/PQTest.sol";
import {PQPrecompiles} from "../contracts/PQPrecompiles.sol";
import {PQAttestation} from "../contracts/examples/pq-passport/original/PQAttestation.sol";
import {PQAttestationPQ} from "../contracts/examples/pq-passport/PQAttestationPQ.sol";

/// Retrofit 3: an assessor role moved from `msg.sender` to ML-DSA-87.
/// `test_attack_*` fails against the original (SERA_UNGUARDED=true).
contract PQPassportTest is PQTest {
    bool internal unguarded;
    address internal registry;
    address internal admin = makeAddr("admin");
    address internal femi = makeAddr("femi"); // the assessor
    address internal attacker = makeAddr("attacker");
    PQKey internal adminKey;
    PQKey internal femiKey;
    PQKey internal attackerKey;
    uint256 internal deadline;
    bytes32 internal constant EVIDENCE = keccak256("evidence");

    function setUp() public {
        unguarded = vm.envOr("SERA_UNGUARDED", false);
        installPQMocks();
        adminKey = pqKey("admin-ml-dsa");
        femiKey = pqKey("femi-ml-dsa");
        attackerKey = pqKey("attacker-ml-dsa");
        registerPQKey(admin, adminKey);
        registerPQKey(femi, femiKey);
        registerPQKey(attacker, attackerKey);
        vm.prank(admin);
        registry = unguarded ? address(new PQAttestation(femi)) : address(new PQAttestationPQ(femi));
        deadline = block.timestamp + 1 hours;
    }

    function _attest(PQKey memory key, uint256 nonce) internal returns (bytes memory) {
        PQAttestationPQ r = PQAttestationPQ(registry);
        return signCall(
            key, r, femi, r.attest.selector, keccak256(abi.encode(attacker, uint64(100), EVIDENCE)), 0, deadline
        );
    }

    function _issue(bytes memory sig) internal {
        if (unguarded) PQAttestation(registry).attest(attacker, 100, EVIDENCE);
        else PQAttestationPQ(registry).attest(attacker, 100, EVIDENCE, 0, deadline, sig);
    }

    function _expectRefused(address signer) internal {
        if (!unguarded) {
            vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, signer));
        }
    }

    function test_attack_assessorsClassicalKeyAlone() public {
        _expectRefused(femi);
        vm.prank(femi); // whoever holds the assessor's ECDSA key
        _issue("");
        assertFalse(PQAttestation(registry).isReady(attacker), "attestation issued with the ECDSA key alone");
    }

    function test_attack_attackersOwnKey() public {
        bytes memory sig = unguarded ? bytes("") : _attest(attackerKey, 0);
        _expectRefused(femi);
        vm.prank(unguarded ? femi : attacker);
        _issue(sig);
        assertFalse(PQAttestation(registry).isReady(attacker), "stranger issued an attestation");
    }

    function test_attack_ownersClassicalKeyCannotReplaceAssessor() public {
        _expectRefused(admin);
        vm.prank(admin);
        if (unguarded) PQAttestation(registry).setAssessor(attacker);
        else PQAttestationPQ(registry).setAssessor(attacker, 0, deadline, "");
        assertEq(PQAttestation(registry).assessor(), femi, "assessor replaced with the ECDSA key alone");
    }

    function test_ok_signedAttestationThenBadge() public {
        vm.skip(unguarded);
        PQAttestationPQ r = PQAttestationPQ(registry);
        bytes memory sig = _attest(femiKey, 0);
        r.attest(attacker, 100, EVIDENCE, 0, deadline, sig);
        assertTrue(r.isReady(attacker));
        vm.prank(attacker); // claiming stays msg.sender-based, as in the original
        r.claimBadge();
        assertTrue(r.hasBadge(attacker));
    }

    function test_ok_signedRevoke() public {
        vm.skip(unguarded);
        PQAttestationPQ r = PQAttestationPQ(registry);
        r.attest(attacker, 100, EVIDENCE, 0, deadline, _attest(femiKey, 0));
        bytes memory sig =
            signCall(femiKey, r, femi, r.revoke.selector, keccak256(abi.encode(attacker)), 0, deadline);
        r.revoke(attacker, 1, deadline, sig);
        assertFalse(r.isReady(attacker));
    }
}
