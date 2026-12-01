// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQTest} from "../contracts/testing/PQTest.sol";
import {OnlyPQ} from "../contracts/PQGuard.sol";
import {PQPrecompiles} from "../contracts/PQPrecompiles.sol";
import {QDayVaultPQ} from "../contracts/examples/qday-vault/QDayVaultPQ.sol";
import {CallerKeyVaultGuarded} from "../contracts/examples/caller-key-vault/CallerKeyVaultGuarded.sol";
import {CrossVmCheckoutPQ} from "../contracts/examples/cross-vm-checkout/CrossVmCheckoutPQ.sol";
import {PQAttestationPQ} from "../contracts/examples/pq-passport/PQAttestationPQ.sol";
import {GasBench} from "../contracts/examples/bench/GasBench.sol";

/// Regression tests for the points raised by the QCAI audit.

/// MISUSE ON PURPOSE: the signer is an argument.
contract SignerFromCalldata is OnlyPQ {
    address public takenBy;

    function take(address signer, uint256 nonce, uint256 deadline, bytes calldata sig)
        external
        onlyPQ(signer, keccak256(abi.encode(signer)), nonce, deadline, sig)
    {
        takenBy = signer;
    }
}

/// Pays the caller. `claim` forgets to sign who that is; `claimBound` signs it.
contract PaysCaller is OnlyPQ {
    address public immutable owner;
    address public paidTo;

    constructor(address owner_) {
        owner = owner_;
    }

    function claim(uint256 nonce, uint256 deadline, bytes calldata sig)
        external
        onlyPQ(owner, bytes32(0), nonce, deadline, sig)
    {
        paidTo = msg.sender;
    }

    function claimBound(uint256 nonce, uint256 deadline, bytes calldata sig)
        external
        onlyPQ(owner, keccak256(abi.encode(msg.sender)), nonce, deadline, sig)
    {
        paidTo = msg.sender;
    }
}

/// MISUSE ON PURPOSE: "cleans up" a nonce, as the audit suggested.
contract ClearsNonces is OnlyPQ {
    address public immutable owner;
    uint256 public runs;

    constructor(address owner_) {
        owner = owner_;
    }

    function act(uint256 nonce, uint256 deadline, bytes calldata sig)
        external
        onlyPQ(owner, bytes32(0), nonce, deadline, sig)
    {
        runs++;
    }

    function cleanUp() external {
        delete pqNonce[owner];
    }
}

contract AuditFindingsTest is PQTest {
    PQKey internal femiKey;
    PQKey internal attackerKey;
    address internal femi = makeAddr("femi");
    address internal attacker = makeAddr("attacker");
    address internal payee = makeAddr("payee");
    uint256 internal deadline;

    function setUp() public {
        installPQMocks();
        femiKey = pqKey("femi-ml-dsa");
        attackerKey = pqKey("attacker-ml-dsa");
        registerPQKey(femi, femiKey);
        registerPQKey(attacker, attackerKey);
        deadline = block.timestamp + 1 hours;
    }

    // ---- finding 1: where `signer` comes from ----

    function test_audit1_signerFromCalldata_letsAnyoneAuthoriseAsThemselves() public {
        SignerFromCalldata c = new SignerFromCalldata();
        bytes memory sig = signCall(
            attackerKey, c, attacker, c.take.selector, keccak256(abi.encode(attacker)), 0, deadline
        );
        c.take(attacker, 0, deadline, sig);
        assertEq(c.takenBy(), attacker, "this is why the signer must come from state");
    }

    function test_audit1_ownSignatureCannotBeAttributedToAnotherSigner() public {
        SignerFromCalldata c = new SignerFromCalldata();
        bytes memory sig =
            signCall(attackerKey, c, femi, c.take.selector, keccak256(abi.encode(femi)), 0, deadline);
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        c.take(femi, 0, deadline, sig);
    }

    /// No guarded function takes a signer argument. An attacker with a valid,
    /// registered, proven key signs naming THEMSELVES as signer, and every
    /// guarded contract still checks its own stored signer.
    function test_audit1_noGuardedContractAcceptsAnotherSigner() public {
        bytes memory refused = abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi);
        vm.startPrank(attacker);

        QDayVaultPQ vault = new QDayVaultPQ{value: 0}(femi);
        bytes memory sig = _asAttacker(vault, vault.withdraw.selector, keccak256(abi.encode(attacker, uint256(0))));
        vm.expectRevert(refused);
        vault.withdraw(payable(attacker), 0, 0, deadline, sig);

        CallerKeyVaultGuarded caller = new CallerKeyVaultGuarded(femi);
        sig = _asAttacker(caller, caller.withdraw.selector, keccak256(abi.encode(attacker, uint256(0))));
        vm.expectRevert(refused);
        caller.withdraw(payable(attacker), 0, 0, deadline, attackerKey.publicKey, sig);

        CrossVmCheckoutPQ shop = new CrossVmCheckoutPQ("qor1receipts", femi);
        sig = _asAttacker(shop, shop.checkout.selector, keccak256(abi.encode("x", false)));
        vm.expectRevert(refused);
        shop.checkout("x", false, 0, deadline, sig);
        sig = _asAttacker(shop, shop.checkoutNativeFails.selector, bytes32(0));
        vm.expectRevert(refused);
        shop.checkoutNativeFails(0, deadline, sig);

        GasBench bench = new GasBench(femi);
        sig = _asAttacker(bench, bench.guarded.selector, keccak256(abi.encode(uint256(1))));
        vm.expectRevert(refused);
        bench.guarded(1, 0, deadline, sig);
        vm.stopPrank();

        // PQ Passport: the signer is state, and only the owner's signature changes it.
        vm.prank(femi);
        PQAttestationPQ registry = new PQAttestationPQ(femi);
        sig = _asAttacker(registry, registry.setAssessor.selector, keccak256(abi.encode(attacker)));
        vm.expectRevert(refused); // femi is the owner here
        registry.setAssessor(attacker, 0, deadline, sig);
        sig = _asAttacker(registry, registry.attest.selector, keccak256(abi.encode(attacker, uint64(100), bytes32(0))));
        vm.expectRevert(refused);
        registry.attest(attacker, 100, bytes32(0), 0, deadline, sig);
        sig = _asAttacker(registry, registry.revoke.selector, keccak256(abi.encode(femi)));
        vm.expectRevert(refused);
        registry.revoke(femi, 0, deadline, sig);
        assertEq(registry.assessor(), femi);
    }

    /// A signature by the attacker, over a digest that names the attacker.
    function _asAttacker(OnlyPQ target, bytes4 selector, bytes32 argsHash) internal returns (bytes memory) {
        return signCall(attackerKey, target, attacker, selector, argsHash, 0, deadline);
    }

    // ---- finding 2: front-running ----

    function test_audit2_frontRunnerOnlyExecutesTheSignedCall() public {
        QDayVaultPQ vault = new QDayVaultPQ{value: 10 ether}(femi);
        bytes memory sig = signCall(
            femiKey, vault, femi, vault.withdraw.selector, keccak256(abi.encode(payee, 1 ether)), 0, deadline
        );
        vm.prank(attacker); // sees the pending call and gets there first
        vault.withdraw(payable(payee), 1 ether, 0, deadline, sig);
        assertEq(payee.balance, 1 ether, "the money still goes where the owner signed");
        assertEq(attacker.balance, 0);

        vm.expectRevert(abi.encodeWithSelector(OnlyPQ.PQReplay.selector, femi, 0, 1));
        vault.withdraw(payable(payee), 1 ether, 0, deadline, sig); // the late original
        assertEq(address(vault).balance, 9 ether, "paid once");
    }

    /// The only unsigned argument anywhere is the ignored public key kept for the
    /// demo. A front-runner may change it; the outcome is the same.
    function test_audit2_changingAnIgnoredArgumentChangesNothing() public {
        CallerKeyVaultGuarded vault = new CallerKeyVaultGuarded{value: 10 ether}(femi);
        bytes memory sig = signCall(
            femiKey, vault, femi, vault.withdraw.selector, keccak256(abi.encode(payee, 1 ether)), 0, deadline
        );
        vm.prank(attacker);
        vault.withdraw(payable(payee), 1 ether, 0, deadline, attackerKey.publicKey, sig);
        assertEq(payee.balance, 1 ether);
        assertEq(attacker.balance, 0);
        assertEq(address(vault).balance, 9 ether);
    }

    function test_audit2_unsignedCallerCanBeFrontRun() public {
        PaysCaller c = new PaysCaller(femi);
        bytes memory sig = signCall(femiKey, c, femi, c.claim.selector, bytes32(0), 0, deadline);
        vm.prank(attacker);
        c.claim(0, deadline, sig);
        assertEq(c.paidTo(), attacker, "this is why the caller must be in argsHash");
    }

    function test_audit2_signedCallerCannotBeFrontRun() public {
        PaysCaller c = new PaysCaller(femi);
        bytes memory sig = signCall(
            femiKey, c, femi, c.claimBound.selector, keccak256(abi.encode(payee)), 0, deadline
        );
        vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        vm.prank(attacker);
        c.claimBound(0, deadline, sig);
        vm.prank(payee);
        c.claimBound(0, deadline, sig);
        assertEq(c.paidTo(), payee);
    }

    // ---- finding 3: the nonce mapping ----

    function test_audit3_oneStorageSlotPerSigner() public {
        QDayVaultPQ vault = new QDayVaultPQ{value: 10 ether}(femi);
        for (uint256 n = 0; n < 3; n++) {
            bytes32 digest = vault.pqDigest(
                femi, vault.withdraw.selector, keccak256(abi.encode(payee, 1 ether)), 0, n, deadline
            );
            bytes memory sig = pqSign(femiKey, abi.encodePacked(digest));
            vm.record();
            vault.withdraw(payable(payee), 1 ether, n, deadline, sig);
            (, bytes32[] memory writes) = vm.accesses(address(vault));
            assertEq(writes.length, 1);
            assertEq(writes[0], keccak256(abi.encode(femi, uint256(0))), "always the same slot");
        }
    }

    function test_audit3_clearingNoncesWouldReopenReplay() public {
        ClearsNonces c = new ClearsNonces(femi);
        bytes memory sig = signCall(femiKey, c, femi, c.act.selector, bytes32(0), 0, deadline);
        c.act(0, deadline, sig);
        c.cleanUp();
        c.act(0, deadline, sig);
        assertEq(c.runs(), 2, "the old signature came back to life");
    }
}
