// SPDX-License-Identifier: Apache-2.0
// Modelled on QDayVault, qorechain/build-before-qday (Apache-2.0),
// workshop-2/01-qday-vault. This is the "before" twin: the ML-DSA-87 check is
// replaced with classical authorisation. Demo only, synthetic funds.
pragma solidity ^0.8.24;

/// @title QDayVaultECDSA
/// @notice A vault that trusts the owner's secp256k1 key: by `msg.sender`, or by
/// an EIP-712 signature anyone may submit (like permits and signed orders).
/// Correct by classical standards; whoever holds the key can empty it.
contract QDayVaultECDSA {
    bytes32 public constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 public constant WITHDRAW_TYPEHASH =
        keccak256("Withdraw(address to,uint256 amount,uint256 nonce,uint256 deadline)");

    address public immutable owner;
    uint256 public nonce;

    event Deposited(address indexed from, uint256 amount);
    event Withdrawn(address indexed to, uint256 amount);

    error NotOwner();
    error BadSignature();
    error BadNonce();
    error Expired();
    error TransferFailed();

    constructor(address owner_) payable {
        owner = owner_;
        if (msg.value > 0) emit Deposited(msg.sender, msg.value);
    }

    receive() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    function withdraw(address payable to, uint256 amount) external {
        if (msg.sender != owner) revert NotOwner();
        _pay(to, amount);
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

    function withdrawWithSig(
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
        if (recovered == address(0) || recovered != owner) revert BadSignature();
        nonce = nonce_ + 1;
        _pay(to, amount);
    }

    function _pay(address payable to, uint256 amount) private {
        emit Withdrawn(to, amount);
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
