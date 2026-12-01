// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQTest} from "../contracts/testing/PQTest.sol";
import {PQPrecompiles} from "../contracts/PQPrecompiles.sol";
import {QDayVaultECDSA} from "../contracts/examples/qday-vault/QDayVaultECDSA.sol";
import {QDayVaultPQ} from "../contracts/examples/qday-vault/QDayVaultPQ.sol";

/// The attacker holds Femi's secp256k1 key and uses it against the vault.
/// `test_attack_*` passes against QDayVaultPQ and fails against the "before"
/// twin (SERA_UNGUARDED=true).
///
/// Foundry's EVM has plain `ecrecover`. On QoreChain (v3.2.8+) `ecrecover` for
/// an account with a PQC key succeeds only while that account's own live window
/// admits the verifying contract, so the testnet drain needs such a window.
contract QDayVaultTest is PQTest {
    bool internal unguarded;
    address payable internal vault;
    address internal femi;
    uint256 internal femiEcdsa;
    address internal attacker = makeAddr("attacker");
    PQKey internal femiKey;
    uint256 internal deadline;

    function setUp() public {
        unguarded = vm.envOr("SERA_UNGUARDED", false);
        installPQMocks();
        (femi, femiEcdsa) = makeAddrAndKey("femi");
        femiKey = pqKey("femi-ml-dsa");
        registerPQKey(femi, femiKey);
        vault = unguarded
            ? payable(address(new QDayVaultECDSA{value: 10 ether}(femi)))
            : payable(address(new QDayVaultPQ{value: 10 ether}(femi)));
        deadline = block.timestamp + 1 hours;
    }

    /// An EIP-712 `Withdraw` signature made with the stolen key, for `target`.
    function _stolenKeySignature(address target) internal view returns (bytes memory) {
        bytes32 domain = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("QDayVault"),
                keccak256("1"),
                block.chainid,
                target
            )
        );
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("Withdraw(address to,uint256 amount,uint256 nonce,uint256 deadline)"),
                attacker,
                10 ether,
                0,
                deadline
            )
        );
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(femiEcdsa, keccak256(abi.encodePacked(hex"1901", domain, structHash)));
        return abi.encodePacked(r, s, v);
    }

    /// Without the guard: the attacker submits from their own account and drains.
    function test_attack_stolenEcdsaKey_signedWithdraw() public {
        bytes memory sig = _stolenKeySignature(vault);
        // `withdrawWithSig` has the same selector and arguments in both vaults.
        if (!unguarded) {
            vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        }
        vm.prank(attacker);
        QDayVaultPQ(vault).withdrawWithSig(payable(attacker), 10 ether, 0, deadline, sig);
        assertEq(vault.balance, 10 ether, "vault drained with a stolen ECDSA key");
    }

    /// Secondary case: the attacker sends as Femi (on chain: while Femi's window is open).
    function test_attack_stolenEcdsaKey_ownerCall() public {
        bytes memory sig = _stolenKeySignature(vault);
        if (!unguarded) {
            vm.expectRevert(abi.encodeWithSelector(PQPrecompiles.PQBadSignature.selector, femi));
        }
        vm.prank(femi);
        if (unguarded) QDayVaultECDSA(vault).withdraw(payable(attacker), 10 ether);
        else QDayVaultPQ(vault).withdraw(payable(attacker), 10 ether, 0, deadline, sig);
        assertEq(vault.balance, 10 ether, "vault drained with a stolen ECDSA key");
    }

    /// Shows the drain itself, on the "before" twin, in every run.
    function test_ok_beforeTwinIsDrained() public {
        QDayVaultECDSA before = new QDayVaultECDSA{value: 10 ether}(femi);
        bytes memory sig = _stolenKeySignature(address(before));
        vm.prank(attacker);
        before.withdrawWithSig(payable(attacker), 10 ether, 0, deadline, sig);
        assertEq(address(before).balance, 0);
        assertEq(attacker.balance, 10 ether);
    }

    /// The owner can still withdraw with the ML-DSA key (guarded vault only).
    function test_ok_ownerWithdrawsWithPqSignature() public {
        vm.skip(unguarded); // only meaningful with the guard
        QDayVaultPQ pq = QDayVaultPQ(vault);
        address to = makeAddr("payee");
        bytes memory sig = signCall(
            femiKey, pq, femi, QDayVaultPQ.withdrawWithSig.selector, keccak256(abi.encode(to, 1 ether)), 0, deadline
        );
        pq.withdrawWithSig(payable(to), 1 ether, 0, deadline, sig);
        assertEq(to.balance, 1 ether);
    }

    /// A recipient that calls back in with the same signature gets nowhere.
    function test_ok_reentrancyCannotReuseSignature() public {
        vm.skip(unguarded); // only meaningful with the guard
        QDayVaultPQ pq = QDayVaultPQ(vault);
        Reenterer r = new Reenterer(pq);
        bytes memory sig = signCall(
            femiKey,
            pq,
            femi,
            QDayVaultPQ.withdrawWithSig.selector,
            keccak256(abi.encode(address(r), 1 ether)),
            0,
            deadline
        );
        r.arm(deadline, sig);
        pq.withdrawWithSig(payable(address(r)), 1 ether, 0, deadline, sig);
        assertEq(address(r).balance, 1 ether);
        assertTrue(r.refused());
    }
}

contract Reenterer {
    QDayVaultPQ internal immutable vault;
    uint256 internal deadline;
    bytes internal sig;
    bool public refused;

    constructor(QDayVaultPQ vault_) {
        vault = vault_;
    }

    function arm(uint256 deadline_, bytes calldata sig_) external {
        deadline = deadline_;
        sig = sig_;
    }

    receive() external payable {
        try vault.withdrawWithSig(payable(address(this)), 1 ether, 0, deadline, sig) {}
        catch {
            refused = true;
        }
    }
}
