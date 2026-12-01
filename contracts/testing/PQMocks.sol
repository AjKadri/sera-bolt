// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {Vm} from "forge-std/Vm.sol";

/// Stand-ins for the QoreChain precompiles, placed with `vm.etch`.
/// Foundry's local EVM does not have them.

contract MockPQKeyStatus {
    struct Key {
        bool registered;
        uint8 algorithmId;
        bytes pubkey;
        bool proven;
    }

    mapping(address => Key) internal keys;

    function set(address account, bool registered, uint8 algorithmId, bytes calldata pubkey, bool proven) external {
        keys[account] = Key(registered, algorithmId, pubkey, proven);
    }

    function pqcKeyStatus(address account) external view returns (bool, uint8, bytes memory, bool) {
        Key storage k = keys[account];
        return (k.registered, k.algorithmId, k.pubkey, k.proven);
    }
}

/// Verifies real ML-DSA-87 signatures through FFI. As observed on the testnet,
/// wrong lengths answer `false` rather than reverting.
contract MockPQVerify {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function pqcVerify(bytes calldata pubkey, bytes calldata signature, bytes calldata message)
        external
        returns (bool)
    {
        if (pubkey.length != 2592 || signature.length != 4627) return false;
        string[] memory cmd = new string[](6);
        cmd[0] = "node";
        cmd[1] = string.concat(vm.projectRoot(), "/contracts/testing/pqffi.mjs");
        cmd[2] = "verify";
        cmd[3] = vm.toString(pubkey);
        cmd[4] = vm.toString(message);
        cmd[5] = vm.toString(signature);
        bytes memory res = vm.ffi(cmd);
        return res.length == 1 && res[0] == 0x01;
    }
}

/// Answers any call with fixed bytes: for short, non-canonical or empty returns.
contract FixedReturn {
    bytes internal data;

    function set(bytes calldata d) external {
        data = d;
    }

    fallback() external {
        bytes memory d = data;
        assembly {
            return(add(d, 32), mload(d))
        }
    }
}
