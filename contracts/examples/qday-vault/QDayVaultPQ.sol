// SPDX-License-Identifier: Apache-2.0
// Retrofit of QDayVaultECDSA (see there for credit) with Sera Bolt.
pragma solidity ^0.8.24;

import {OnlyPQ} from "../../PQGuard.sol";

/// @title QDayVaultPQ
/// @notice The same vault, authorised by the owner's registered ML-DSA-87 key.
contract QDayVaultPQ is OnlyPQ {
    address public immutable owner;

    event Deposited(address indexed from, uint256 amount);
    event Withdrawn(address indexed to, uint256 amount);

    error NotOwner();
    error TransferFailed();

    constructor(address owner_) payable {
        owner = owner_;
        if (msg.value > 0) emit Deposited(msg.sender, msg.value);
    }

    receive() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    /// Owner-sent withdrawal: `msg.sender` alone is no longer enough.
    function withdraw(address payable to, uint256 amount, uint256 nonce, uint256 deadline, bytes calldata pqSig)
        external
        onlyPQ(owner, keccak256(abi.encode(to, amount)), nonce, deadline, pqSig)
    {
        if (msg.sender != owner) revert NotOwner();
        _pay(to, amount);
    }

    /// Signed withdrawal anyone may submit.
    function withdrawWithSig(address payable to, uint256 amount, uint256 nonce, uint256 deadline, bytes calldata pqSig)
        external
        onlyPQ(owner, keccak256(abi.encode(to, amount)), nonce, deadline, pqSig)
    {
        _pay(to, amount);
    }

    function _pay(address payable to, uint256 amount) private {
        emit Withdrawn(to, amount);
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
