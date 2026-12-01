// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {PQPrecompiles} from "./PQPrecompiles.sol";

/// @title OnlyPQ (Sera Bolt)
/// @notice Inherit, then put `onlyPQ(...)` on a function: it runs only with an
/// ML-DSA-87 signature from `signer`'s registered key over exactly this call.
///
/// The signature is bound to: chain id, this contract, `signer`, the function
/// selector, `argsHash`, the QOR sent with the call, the signer's nonce and a
/// deadline. Anyone may submit it; `msg.sender` is not part of the check.
///
/// Integrator rules. The library cannot enforce them:
///  - `signer` must come from the contract's own state (an owner, a guardian),
///    or be `msg.sender`. If it comes from calldata, anyone names themselves as
///    signer and authorises the call with their own key.
///  - `argsHash` must cover every argument that changes what the function does:
///    `keccak256(abi.encode(arg1, arg2, ...))`.
///  - `msg.sender` is not signed. A pending call can be submitted by anyone who
///    sees it, so a function that pays or credits `msg.sender` must put the
///    intended address into `argsHash`.
///
/// Nonces are sequential per signer and are never cleared: clearing one would make
/// old signatures valid again. A signature stays usable until its deadline or
/// until that nonce is used, so keep deadlines short. Rotating the key cancels it.
abstract contract OnlyPQ {
    bytes32 public constant PQ_DOMAIN = keccak256("SeraBolt:OnlyPQ:v1");

    /// Next nonce for each signer; used up on success only.
    mapping(address signer => uint256) public pqNonce;

    error PQExpired(uint256 deadline);
    error PQReplay(address signer, uint256 nonce, uint256 expected);

    event PQAuthorized(address indexed signer, bytes4 indexed selector, uint256 nonce);

    modifier onlyPQ(address signer, bytes32 argsHash, uint256 nonce, uint256 deadline, bytes calldata signature) {
        _requirePQ(signer, argsHash, nonce, deadline, signature);
        _;
    }

    /// The 32 bytes `signer` signs with ML-DSA-87.
    function pqDigest(address signer, bytes4 selector, bytes32 argsHash, uint256 value, uint256 nonce, uint256 deadline)
        public
        view
        returns (bytes32)
    {
        return keccak256(
            abi.encode(PQ_DOMAIN, block.chainid, address(this), signer, selector, argsHash, value, nonce, deadline)
        );
    }

    function _requirePQ(address signer, bytes32 argsHash, uint256 nonce, uint256 deadline, bytes calldata signature)
        internal
    {
        if (block.timestamp > deadline) revert PQExpired(deadline);
        uint256 expected = pqNonce[signer];
        if (nonce != expected) revert PQReplay(signer, nonce, expected);
        PQPrecompiles.requireSignature(
            signer, pqDigest(signer, msg.sig, argsHash, msg.value, nonce, deadline), signature
        );
        // Used up before the function body runs, so a re-entrant call cannot reuse it.
        pqNonce[signer] = nonce + 1;
        emit PQAuthorized(signer, msg.sig, nonce);
    }
}
