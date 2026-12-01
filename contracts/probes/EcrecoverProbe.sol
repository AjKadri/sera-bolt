// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

/// Records what `ecrecover` answers inside a mined transaction.
contract EcrecoverProbe {
    event Recovered(address signer);

    function probe(bytes32 digest, uint8 v, bytes32 r, bytes32 s) external returns (address signer) {
        signer = ecrecover(digest, v, r, s);
        emit Recovered(signer);
    }
}
