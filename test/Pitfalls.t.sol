// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQTest} from "../contracts/testing/PQTest.sol";
import {PQPrecompiles} from "../contracts/PQPrecompiles.sol";
import {IQorePQC} from "../contracts/interfaces/IQorePQC.sol";

/// Hand-written guards, each with one mistake, and the attack that gets through.
/// AttackMatrix.t.sol shows `OnlyPQ` refusing the same attacks.
contract NaiveCallerKey {
    function check(bytes calldata pubkey, bytes calldata sig, bytes32 digest) external view returns (bool) {
        return IQorePQC(PQPrecompiles.PQC_VERIFY).pqcVerify(pubkey, sig, abi.encodePacked(digest));
    }
}

contract NaiveRegisteredOnly {
    function check(address signer) external view returns (bool) {
        (bool registered,,,) = IQorePQC(PQPrecompiles.PQC_KEY_STATUS).pqcKeyStatus(signer);
        return registered;
    }
}

contract NaiveNoLengthCheck {
    /// "Reverts on failure" - but an inactive address succeeds with no data.
    function check(bytes calldata sig, bytes32 digest) external view returns (bool) {
        (bool ok,) = PQPrecompiles.PQC_VERIFY.staticcall(
            abi.encodeCall(IQorePQC.pqcVerify, (new bytes(2592), sig, abi.encodePacked(digest)))
        );
        return ok;
    }
}

/// Checks the registered key, but signs neither a nonce nor this contract.
contract NaiveNoDomain {
    address public immutable owner;
    uint256 public paid;

    constructor(address owner_) {
        owner = owner_;
    }

    function pay(uint256 amount, bytes calldata sig) external {
        require(
            IQorePQC(PQPrecompiles.PQC_VERIFY).pqcVerify(
                PQPrecompiles.registeredKey(owner), sig, abi.encodePacked("pay", amount)
            )
        );
        paid += amount;
    }
}

/// DEFENCE IN DEPTH. Rivet's second finding: a registry that remembers only the
/// current key lets a deactivated key return after rotating away and back. On
/// QoreChain this cannot happen today: the chain refuses to rotate back to a
/// retired key (code 232, testnet tx 321FDD1DA0E0945E0ADD13EF173F366F57F8919CFCD0C766D1981A64D744B890).
/// The mock allows it, to show what a contract-side key list must not rely on.
contract NaiveKeyRegistry {
    mapping(address => bytes32) public current;
    mapping(address => bytes32) public deactivated;

    function register() external {
        bytes32 h = keccak256(PQPrecompiles.registeredKey(msg.sender));
        require(h != deactivated[msg.sender], "revoked");
        current[msg.sender] = h;
    }

    function deactivate() external {
        deactivated[msg.sender] = current[msg.sender];
        delete current[msg.sender];
    }
}

contract PitfallsTest is PQTest {
    PQKey internal femiKey;
    PQKey internal attackerKey;
    address internal femi = makeAddr("femi");

    function setUp() public {
        installPQMocks();
        femiKey = pqKey("femi-ml-dsa");
        attackerKey = pqKey("attacker-ml-dsa");
        registerPQKey(femi, femiKey);
    }

    function test_pitfall_callerSuppliedKeyAcceptsAttacker() public {
        bytes32 digest = keccak256("drain");
        bytes memory sig = pqSign(attackerKey, abi.encodePacked(digest));
        assertTrue(new NaiveCallerKey().check(attackerKey.publicKey, sig, digest));
    }

    function test_pitfall_registeredWithoutProofAccepted() public {
        setPQKey(femi, true, 1, attackerKey.publicKey, false);
        assertTrue(new NaiveRegisteredOnly().check(femi));
    }

    function test_pitfall_emptyReturnReadAsSuccess() public {
        vm.etch(PQPrecompiles.PQC_VERIFY, "");
        assertTrue(new NaiveNoLengthCheck().check(hex"00", keccak256("anything")));
    }

    function test_pitfall_replayAndCrossContractReplay() public {
        NaiveNoDomain a = new NaiveNoDomain(femi);
        NaiveNoDomain b = new NaiveNoDomain(femi);
        bytes memory sig = pqSign(femiKey, abi.encodePacked("pay", uint256(5)));
        a.pay(5, sig);
        a.pay(5, sig);
        b.pay(5, sig);
        assertEq(a.paid() + b.paid(), 15, "one signature, three payments");
    }

    function test_pitfall_defenceInDepth_deactivatedKeyReturnsAfterKeySwitch() public {
        NaiveKeyRegistry reg = new NaiveKeyRegistry();
        vm.startPrank(femi);
        reg.register(); // key A
        reg.deactivate(); // A revoked
        vm.stopPrank();
        setPQKey(femi, true, 1, attackerKey.publicKey, true); // switch to B
        vm.startPrank(femi);
        reg.register();
        reg.deactivate(); // B revoked: A is forgotten
        vm.stopPrank();
        registerPQKey(femi, femiKey); // back to A (the mock allows it)
        vm.prank(femi);
        reg.register();
        assertEq(reg.current(femi), keccak256(femiKey.publicKey), "revoked key A is active again");
    }
}
