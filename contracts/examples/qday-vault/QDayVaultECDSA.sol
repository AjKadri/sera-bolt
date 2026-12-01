// SPDX-License-Identifier: Apache-2.0
// Modelled on QDayVault, qorechain/build-before-qday (Apache-2.0). A classical
// twin for the secondary demo row. Demo only, synthetic funds.
pragma solidity ^0.8.24;

/// @title QDayVaultECDSA
/// @notice A vault that trusts the guardian's secp256k1 key: an EIP-712
/// signature anyone may submit, like permits and signed orders.
///
/// On QoreChain (v3.2.8+) `ecrecover` for an account with a PQC key succeeds only
/// while that account's own window admits this contract. Draining it with a
/// stolen key therefore REQUIRES A WINDOW THE GUARDIAN OPENED BY HAND (manual
/// windows cannot name specific contracts). QoreX's per-transaction windows are
/// scoped and short, and close once used.
contract QDayVaultECDSA {
    bytes32 public constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 public constant WITHDRAW_TYPEHASH =
        keccak256("Withdraw(address to,uint256 amount,uint256 nonce,uint256 deadline)");

    address public immutable guardian;
    uint256 public nonce;

    event Deposited(address indexed from, uint256 amount);
    event Withdrawn(address indexed to, uint256 amount);

    error BadSignature();
    error BadNonce();
    error Expired();
    error TransferFailed();

    constructor(address guardian_) payable {
        guardian = guardian_;
        if (msg.value > 0) emit Deposited(msg.sender, msg.value);
    }

    receive() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    function withdrawDigest(address to, uint256 amount, uint256 nonce_, uint256 deadline)
        public
        view
        returns (bytes32)
    {
        bytes32 domain = keccak256(
            abi.encode(
                DOMAIN_TYPEHASH, keccak256("QDayVault"), keccak256("1"), block.chainid, address(this)
            )
        );
        bytes32 structHash = keccak256(abi.encode(WITHDRAW_TYPEHASH, to, amount, nonce_, deadline));
        return keccak256(abi.encodePacked(hex"1901", domain, structHash));
    }

    function withdraw(
        address payable to,
        uint256 amount,
        uint256 nonce_,
        uint256 deadline,
        bytes calldata ecdsaSig
    ) external {
        if (block.timestamp > deadline) revert Expired();
        if (nonce_ != nonce) revert BadNonce();
        if (ecdsaSig.length != 65) revert BadSignature();
        bytes32 r = bytes32(ecdsaSig[0:32]);
        bytes32 s = bytes32(ecdsaSig[32:64]);
        uint8 v = uint8(ecdsaSig[64]);
        // Reject the malleable upper half of s.
        if (uint256(s) > 0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0) revert BadSignature();
        address recovered = ecrecover(withdrawDigest(to, amount, nonce_, deadline), v, r, s);
        if (recovered == address(0) || recovered != guardian) revert BadSignature();
        nonce = nonce_ + 1;
        emit Withdrawn(to, amount);
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
