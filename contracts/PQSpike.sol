// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {IQorePQC} from "./interfaces/IQorePQC.sol";

/// @title PQSpike
/// @notice Milestone A0: calls pqcKeyStatus and pqcVerify from a contract on
/// the QoreChain testnet. A throwaway probe, not the Sera Bolt library.
/// @dev Both precompiles are called low-level so the return length is checked:
/// an inactive precompile address returns success with empty data.
contract PQSpike {
    address public constant PQC_VERIFY = 0x0000000000000000000000000000000000000a01;
    address public constant PQC_KEY_STATUS = 0x0000000000000000000000000000000000000a02;
    uint8 public constant ML_DSA_87 = 1;

    event PQCheckPassed(
        address indexed signer,
        uint8 algorithmId,
        bytes32 pubkeyHash,
        uint256 pubkeyLength,
        uint256 keyStatusReturnLength,
        uint256 verifyReturnLength
    );

    error PQPrecompileInactive(address precompile);
    error PQKeyNotRegistered(address signer);
    error PQNoPossessionProof(address signer);
    error PQWrongAlgorithm(uint8 algorithmId);
    error PQBadSignature(address signer);

    /// The exact bytes `signer` signs for this spike.
    function message(address signer) public view returns (bytes memory) {
        return abi.encodePacked("SeraBolt:spike:v1", block.chainid, address(this), signer);
    }

    /// Reverts unless `signature` was made by the key `signer` registered on chain.
    /// The public key is read from the registry, never taken from the caller.
    function check(address signer, bytes calldata signature) external {
        (bool ok, bytes memory ret) = keyStatusRaw(signer);
        // Head (4 words) plus the length word of the dynamic pubkey.
        if (!ok || ret.length < 160) revert PQPrecompileInactive(PQC_KEY_STATUS);
        (bool registered, uint8 algorithmId, bytes memory pubkey, bool proven) =
            abi.decode(ret, (bool, uint8, bytes, bool));
        if (!registered) revert PQKeyNotRegistered(signer);
        if (!proven) revert PQNoPossessionProof(signer);
        if (algorithmId != ML_DSA_87) revert PQWrongAlgorithm(algorithmId);

        (bool vok, bytes memory vret) =
            PQC_VERIFY.staticcall(abi.encodeCall(IQorePQC.pqcVerify, (pubkey, signature, message(signer))));
        if (!vok || vret.length != 32) revert PQPrecompileInactive(PQC_VERIFY);
        if (!abi.decode(vret, (bool))) revert PQBadSignature(signer);

        emit PQCheckPassed(signer, algorithmId, keccak256(pubkey), pubkey.length, ret.length, vret.length);
    }

    /// What this contract actually receives from pqcKeyStatus.
    function keyStatusRaw(address signer) public view returns (bool ok, bytes memory ret) {
        return PQC_KEY_STATUS.staticcall(abi.encodeCall(IQorePQC.pqcKeyStatus, (signer)));
    }
}
