// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {IQorePQC} from "./interfaces/IQorePQC.sol";

/// @title PQPrecompiles
/// @notice Fail-closed calls to QoreChain's PQC precompiles.
///
/// The pitfalls handled here:
///  - the public key is read from the chain's registry, never from the caller;
///  - a registered key counts only with a proof of possession and ML-DSA-87;
///  - an inactive precompile address returns success with no data, so every
///    return length is checked;
///  - anything unexpected reverts with a named error.
library PQPrecompiles {
    address internal constant PQC_VERIFY = 0x0000000000000000000000000000000000000a01;
    address internal constant PQC_KEY_STATUS = 0x0000000000000000000000000000000000000a02;

    uint8 internal constant ML_DSA_87 = 1;
    uint256 internal constant PUBLIC_KEY_LENGTH = 2592;
    uint256 internal constant SIGNATURE_LENGTH = 4627;

    /// The precompile answered with missing or short data: it is not active here.
    error PQPrecompileInactive(address precompile);
    /// The precompile call itself failed.
    error PQPrecompileFailed(address precompile);
    error PQKeyNotRegistered(address signer);
    error PQNoPossessionProof(address signer);
    error PQWrongAlgorithm(address signer, uint8 algorithmId);
    error PQBadSignature(address signer);

    /// The ML-DSA-87 key `signer` currently has registered and proven.
    function registeredKey(address signer) internal view returns (bytes memory) {
        (bool ok, bytes memory ret) = PQC_KEY_STATUS.staticcall(abi.encodeCall(IQorePQC.pqcKeyStatus, (signer)));
        if (!ok) revert PQPrecompileFailed(PQC_KEY_STATUS);
        // Four head words plus the length word of the dynamic public key.
        if (ret.length < 160) revert PQPrecompileInactive(PQC_KEY_STATUS);
        (bool registered, uint8 algorithmId, bytes memory pubkey, bool proven) =
            abi.decode(ret, (bool, uint8, bytes, bool));
        if (!registered) revert PQKeyNotRegistered(signer);
        if (!proven) revert PQNoPossessionProof(signer);
        if (algorithmId != ML_DSA_87 || pubkey.length != PUBLIC_KEY_LENGTH) {
            revert PQWrongAlgorithm(signer, algorithmId);
        }
        return pubkey;
    }

    /// Reverts unless `signature` over the 32 bytes of `digest` was made with the
    /// key `signer` has registered. The signed message is never empty.
    function requireSignature(address signer, bytes32 digest, bytes calldata signature) internal view {
        bytes memory pubkey = registeredKey(signer);
        if (signature.length != SIGNATURE_LENGTH) revert PQBadSignature(signer);
        (bool ok, bytes memory ret) = PQC_VERIFY.staticcall(
            abi.encodeCall(IQorePQC.pqcVerify, (pubkey, signature, abi.encodePacked(digest)))
        );
        if (!ok) revert PQPrecompileFailed(PQC_VERIFY);
        if (ret.length != 32) revert PQPrecompileInactive(PQC_VERIFY);
        // Strict: only the canonical `true` passes.
        if (abi.decode(ret, (uint256)) != 1) revert PQBadSignature(signer);
    }
}
