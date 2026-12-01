// SPDX-License-Identifier: Apache-2.0
// CallerKeyVault retrofitted with Sera Bolt. Demo only.
pragma solidity ^0.8.24;

import {OnlyPQ} from "../../PQGuard.sol";

/// @title CallerKeyVaultGuarded - the "after"
/// @notice Same function and arguments as CallerKeyVault, so the identical call
/// can be sent to both. `OnlyPQ` takes the key from the chain's registry; the
/// caller's `pqPubkey` is never read.
contract CallerKeyVaultGuarded is OnlyPQ {
    address public immutable guardian;

    event Withdrawn(address indexed to, uint256 amount);

    error TransferFailed();

    constructor(address guardian_) payable {
        guardian = guardian_;
    }

    function withdraw(
        address payable to,
        uint256 amount,
        uint256 nonce,
        uint256 deadline,
        bytes calldata, /* pqPubkey: ignored */
        bytes calldata pqSig
    ) external onlyPQ(guardian, keccak256(abi.encode(to, amount)), nonce, deadline, pqSig) {
        emit Withdrawn(to, amount);
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
