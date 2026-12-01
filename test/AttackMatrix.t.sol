// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQTest} from "../contracts/testing/PQTest.sol";
import {FixedReturn} from "../contracts/testing/PQMocks.sol";
import {OnlyPQ} from "../contracts/PQGuard.sol";
import {PQPrecompiles} from "../contracts/PQPrecompiles.sol";

/// The smallest guarded contract. `move` records who value would go to.
contract GuardedBox is OnlyPQ {
    address public immutable owner;
    uint256 public moved;

    constructor(address owner_) {
        owner = owner_;
    }

    function move(address to, uint256 amount, uint256 nonce, uint256 deadline, bytes calldata sig)
        external
        payable
        virtual
        onlyPQ(owner, keccak256(abi.encode(to, amount)), nonce, deadline, sig)
    {
        moved += amount;
    }

    /// Same arguments, different function: for cross-function replay.
    function burn(address to, uint256 amount, uint256 nonce, uint256 deadline, bytes calldata sig)
        external
        payable
        virtual
        onlyPQ(owner, keccak256(abi.encode(to, amount)), nonce, deadline, sig)
    {
        moved += amount;
    }
}

/// GuardedBox with the `onlyPQ` line removed, and nothing else.
contract UnguardedBox is GuardedBox {
    constructor(address owner_) GuardedBox(owner_) {}

    function move(address, uint256 amount, uint256, uint256, bytes calldata) external payable override {
        moved += amount;
    }

    function burn(address, uint256 amount, uint256, uint256, bytes calldata) external payable override {
        moved += amount;
    }
}

/// Every `test_attack_*` passes with the guard and fails without it:
///   SERA_UNGUARDED=true forge test --match-contract AttackMatrix
contract AttackMatrixTest is PQTest {
    bool internal unguarded;
    GuardedBox internal box;
    PQKey internal femiKey;
    PQKey internal attackerKey;
    PQKey internal newKey;
    address internal femi;
    uint256 internal femiEcdsa;
    address internal attacker = makeAddr("attacker");
    address internal to = makeAddr("payee");
    uint256 internal deadline;

    function setUp() public {
        unguarded = vm.envOr("SERA_UNGUARDED", false);
        installPQMocks();
        (femi, femiEcdsa) = makeAddrAndKey("femi");
        femiKey = pqKey("femi-ml-dsa");
        attackerKey = pqKey("attacker-ml-dsa");
        newKey = pqKey("femi-ml-dsa-rotated");
        registerPQKey(femi, femiKey);
        registerPQKey(attacker, attackerKey);
        box = _deployBox(femi);
        deadline = block.timestamp + 1 hours;
    }

    function _deployBox(address owner_) internal returns (GuardedBox) {
        return unguarded ? GuardedBox(new UnguardedBox(owner_)) : new GuardedBox(owner_);
    }

    function _sign(PQKey memory key, OnlyPQ target) internal returns (bytes memory) {
        return signCall(key, target, femi, GuardedBox.move.selector, keccak256(abi.encode(to, uint256(1))), 0, deadline);
    }

    function _move(bytes memory sig) internal {
        vm.prank(attacker);
        box.move(to, 1, 0, deadline, sig);
    }

    function _expectBadSignature() internal {
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
    }

    // ---- the legitimate path (passes with and without the guard) ----

    function test_ok_ownerSignature_relayedByAnyone() public {
        _move(_sign(femiKey, box));
        assertEq(box.moved(), 1);
    }

    // ---- the attack classes of the plan, section 3 ----

    function test_attack_ecdsaOnlyCall() public {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(femiEcdsa, keccak256("move"));
        _expectBadSignature();
        vm.prank(femi); // msg.sender is the owner, holding only the ECDSA key
        box.move(to, 1, 0, deadline, abi.encodePacked(r, s, v));
    }

    function test_attack_attackersOwnValidKeyAndSignature() public {
        bytes memory sig = _sign(attackerKey, box);
        _expectBadSignature();
        _move(sig);
    }

    function test_attack_unregisteredKey() public {
        setPQKey(femi, false, 0, "", false);
        bytes memory sig = _sign(femiKey, box);
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQKeyNotRegistered.selector, femi));
        _move(sig);
    }

    function test_attack_keyWithoutProofOfPossession() public {
        setPQKey(femi, true, 1, femiKey.publicKey, false);
        bytes memory sig = _sign(femiKey, box);
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQNoPossessionProof.selector, femi));
        _move(sig);
    }

    function test_attack_replayedSignature() public {
        bytes memory sig = _sign(femiKey, box);
        _move(sig);
        vm.expectRevert(abi.encodeWithSelector(OnlyPQ.PQReplay.selector, femi, 0, 1));
        _move(sig);
    }

    function test_attack_replayWithBumpedNonce() public {
        bytes memory sig = _sign(femiKey, box);
        _move(sig);
        _expectBadSignature();
        vm.prank(attacker);
        box.move(to, 1, 1, deadline, sig);
    }

    function test_attack_signatureForAnotherContract() public {
        bytes memory sig = _sign(femiKey, _deployBox(femi));
        _expectBadSignature();
        _move(sig);
    }

    function test_attack_signatureForAnotherChain() public {
        uint256 here = block.chainid;
        vm.chainId(9801);
        bytes memory sig = _sign(femiKey, box);
        vm.chainId(here);
        _expectBadSignature();
        _move(sig);
    }

    function test_attack_signatureForAnotherFunction() public {
        bytes memory sig = _sign(femiKey, box);
        _expectBadSignature();
        box.burn(to, 1, 0, deadline, sig);
    }

    function test_attack_tamperedRecipient() public {
        bytes memory sig = _sign(femiKey, box);
        _expectBadSignature();
        box.move(attacker, 1, 0, deadline, sig);
    }

    function test_attack_tamperedAmount() public {
        bytes memory sig = _sign(femiKey, box);
        _expectBadSignature();
        box.move(to, 1000, 0, deadline, sig);
    }

    function test_attack_addedValue() public {
        bytes memory sig = _sign(femiKey, box);
        _expectBadSignature();
        box.move{value: 1}(to, 1, 0, deadline, sig);
    }

    function test_attack_extendedDeadline() public {
        bytes memory sig = _sign(femiKey, box);
        _expectBadSignature();
        box.move(to, 1, 0, deadline + 1, sig);
    }

    function test_attack_expiredDeadline() public {
        bytes memory sig = _sign(femiKey, box);
        vm.warp(deadline + 1);
        vm.expectRevert(abi.encodeWithSelector(OnlyPQ.PQExpired.selector, deadline));
        _move(sig);
    }

    // ---- precompile edge cases (section 4) ----

    function test_attack_keyStatusInactive_emptyReturn() public {
        bytes memory sig = _sign(femiKey, box);
        vm.etch(PQPrecompiles.PQC_KEY_STATUS, "");
        vm.expectRevert(
            abi.encodeWithSelector(PQPrecompiles.PQPrecompileInactive.selector, PQPrecompiles.PQC_KEY_STATUS)
        );
        _move(sig);
    }

    function test_attack_verifyInactive_emptyReturn() public {
        vm.etch(PQPrecompiles.PQC_VERIFY, "");
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQPrecompileInactive.selector, PQPrecompiles.PQC_VERIFY));
        _move(new bytes(4627));
    }

    function test_attack_keyStatusShortReturn() public {
        _fixed(PQPrecompiles.PQC_KEY_STATUS, abi.encode(true));
        vm.expectRevert(
            abi.encodeWithSelector(PQPrecompiles.PQPrecompileInactive.selector, PQPrecompiles.PQC_KEY_STATUS)
        );
        _move(new bytes(4627));
    }

    function test_attack_keyStatusReverts() public {
        vm.etch(PQPrecompiles.PQC_KEY_STATUS, hex"fe");
        vm.expectRevert(
            abi.encodeWithSelector(PQPrecompiles.PQPrecompileFailed.selector, PQPrecompiles.PQC_KEY_STATUS)
        );
        _move(new bytes(4627));
    }

    function test_attack_verifyReverts() public {
        vm.etch(PQPrecompiles.PQC_VERIFY, hex"fe");
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQPrecompileFailed.selector, PQPrecompiles.PQC_VERIFY));
        _move(new bytes(4627));
    }

    function test_attack_verifyReturnsNonCanonicalTrue() public {
        _fixed(PQPrecompiles.PQC_VERIFY, abi.encode(uint256(2)));
        _expectBadSignature();
        _move(new bytes(4627));
    }

    function test_attack_wrongAlgorithm() public {
        setPQKey(femi, true, 2, femiKey.publicKey, true);
        bytes memory sig = _sign(femiKey, box);
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQWrongAlgorithm.selector, femi, 2));
        _move(sig);
    }

    function test_attack_wrongLengthSignature() public {
        _expectBadSignature();
        _move(hex"01");
    }

    /// Rivet's finding F-1: before testnet block 10,654,800 pqcVerify rejected
    /// signatures over the empty message. The guard always signs 32 bytes.
    function test_ok_emptyMessageNeverSent() public {
        bytes32 digest = box.pqDigest(
            femi, GuardedBox.move.selector, keccak256(abi.encode(to, uint256(1))), 0, 0, deadline
        );
        bytes memory sig = pqSign(femiKey, abi.encodePacked(digest));
        if (!unguarded) {
            vm.expectCall(
                PQPrecompiles.PQC_VERIFY,
                abi.encodeWithSignature(
                    "pqcVerify(bytes,bytes,bytes)", femiKey.publicKey, sig, abi.encodePacked(digest)
                )
            );
        }
        _move(sig);
    }

    // ---- key rotation and revocation ----

    function test_attack_oldKeyAfterRotationMidFlight() public {
        bytes memory sig = _sign(femiKey, box); // signed, not yet submitted
        registerPQKey(femi, newKey); // rotated on chain
        _expectBadSignature();
        _move(sig);
    }

    function test_ok_newKeyWorksAfterRotation() public {
        registerPQKey(femi, newKey);
        _move(_sign(newKey, box));
        assertEq(box.moved(), 1);
    }

    function test_attack_revokedKey() public {
        setPQKey(femi, false, 0, "", false);
        bytes memory sig = _sign(femiKey, box);
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQKeyNotRegistered.selector, femi));
        _move(sig);
    }

    // ---- nonce behaviour ----

    function test_attack_failedAttemptDoesNotBurnNonce() public {
        bytes memory good = _sign(femiKey, box);
        bytes memory bad = _sign(attackerKey, box);
        _expectBadSignature();
        _move(bad);
        _move(good);
        assertEq(box.pqNonce(femi), 1);
    }

    function _fixed(address at, bytes memory data) internal {
        vm.etch(at, address(new FixedReturn()).code);
        FixedReturn(payable(at)).set(data);
    }
}
