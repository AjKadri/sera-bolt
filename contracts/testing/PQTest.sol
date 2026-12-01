// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PQPrecompiles} from "../PQPrecompiles.sol";
import {OnlyPQ} from "../PQGuard.sol";
import {MockPQKeyStatus, MockPQVerify} from "./PQMocks.sol";

/// @title PQTest
/// @notice Base for testing a contract retrofitted with `OnlyPQ`: mock
/// precompiles plus real ML-DSA-87 keys and signatures. Needs `ffi = true`
/// and `npm install` (for the qorechain pqc package).
abstract contract PQTest is Test {
    struct PQKey {
        bytes32 seed;
        bytes publicKey;
    }

    function installPQMocks() internal {
        vm.etch(PQPrecompiles.PQC_VERIFY, address(new MockPQVerify()).code);
        vm.etch(PQPrecompiles.PQC_KEY_STATUS, address(new MockPQKeyStatus()).code);
        vm.allowCheatcodes(PQPrecompiles.PQC_VERIFY);
    }

    function pqKey(string memory label) internal returns (PQKey memory key) {
        key.seed = keccak256(bytes(label));
        key.publicKey = _ffi("keygen", vm.toString(key.seed), "");
    }

    /// Register `key` for `account` as the chain would, with a proof of possession.
    function registerPQKey(address account, PQKey memory key) internal {
        setPQKey(account, true, 1, key.publicKey, true);
    }

    function setPQKey(address account, bool registered, uint8 algorithmId, bytes memory pubkey, bool proven)
        internal
    {
        MockPQKeyStatus(PQPrecompiles.PQC_KEY_STATUS).set(account, registered, algorithmId, pubkey, proven);
    }

    function pqSign(PQKey memory key, bytes memory message) internal returns (bytes memory) {
        return _ffi("sign", vm.toString(key.seed), vm.toString(message));
    }

    /// Sign one guarded call of `target` for `signer` at its current nonce.
    function signCall(
        PQKey memory key,
        OnlyPQ target,
        address signer,
        bytes4 selector,
        bytes32 argsHash,
        uint256 value,
        uint256 deadline
    ) internal returns (bytes memory) {
        bytes32 digest = target.pqDigest(signer, selector, argsHash, value, target.pqNonce(signer), deadline);
        return pqSign(key, abi.encodePacked(digest));
    }

    function _ffi(string memory cmdName, string memory a, string memory b) private returns (bytes memory) {
        bool two = bytes(b).length > 0;
        string[] memory cmd = new string[](two ? 5 : 4);
        cmd[0] = "node";
        cmd[1] = string.concat(vm.projectRoot(), "/contracts/testing/pqffi.mjs");
        cmd[2] = cmdName;
        cmd[3] = a;
        if (two) cmd[4] = b;
        return vm.ffi(cmd);
    }
}
