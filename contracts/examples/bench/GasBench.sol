// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {OnlyPQ} from "../../PQGuard.sol";

/// The same storage write with and without the guard, to measure its cost.
contract GasBench is OnlyPQ {
    address public immutable owner;
    uint256 public count = 1; // non-zero, so neither path pays the first-write cost

    constructor(address owner_) {
        owner = owner_;
    }

    function unguarded(uint256 by) external {
        count += by;
    }

    function guarded(uint256 by, uint256 nonce, uint256 deadline, bytes calldata pqSig)
        external
        onlyPQ(owner, keccak256(abi.encode(by)), nonce, deadline, pqSig)
    {
        count += by;
    }
}
