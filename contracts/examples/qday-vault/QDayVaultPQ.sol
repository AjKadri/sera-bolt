// SPDX-License-Identifier: Apache-2.0
// Retrofit of QDayVault (original/QDayVault.sol) from
// qorechain/build-before-qday (Apache-2.0), using Sera Bolt.
pragma solidity ^0.8.24;

import {OnlyPQ} from "../../PQGuard.sol";

/// @title QDayVaultPQ
/// @notice QDayVault with its hand-written post-quantum check replaced by
/// `OnlyPQ`: money leaves only with the guardian's ML-DSA-87 signature.
contract QDayVaultPQ is OnlyPQ {
    /// The QoreChain account whose registered ML-DSA-87 key authorises withdrawals.
    address public immutable guardian;

    event Deposited(address indexed from, uint256 amount);
    event Withdrawn(address indexed to, uint256 amount);

    error TransferFailed();

    constructor(address guardian_) payable {
        guardian = guardian_;
        if (msg.value > 0) emit Deposited(msg.sender, msg.value);
    }

    receive() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    function withdraw(address payable to, uint256 amount, uint256 nonce, uint256 deadline, bytes calldata pqSig)
        external
        onlyPQ(guardian, keccak256(abi.encode(to, amount)), nonce, deadline, pqSig)
    {
        emit Withdrawn(to, amount);
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
