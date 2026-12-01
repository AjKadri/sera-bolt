// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

/// QoreChain post-quantum precompiles (active on the qorechain-diana testnet).
/// Same signatures as qorechain-core `contracts/interfaces/IQorePQC.sol`.
interface IQorePQC {
    /// ML-DSA-87 (FIPS 204): 2592-byte key, 4627-byte signature.
    function pqcVerify(bytes calldata pubkey, bytes calldata signature, bytes calldata message)
        external
        view
        returns (bool valid);

    /// The key an account registered on chain. algorithmId 1 = ML-DSA-87.
    function pqcKeyStatus(address account)
        external
        view
        returns (bool registered, uint8 algorithmId, bytes memory pubkey, bool possessionProven);
}
