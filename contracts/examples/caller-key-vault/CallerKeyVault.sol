// SPDX-License-Identifier: Apache-2.0
// Modelled on QDayVault, qorechain/build-before-qday (Apache-2.0), with one
// mistake added on purpose. Demo only, synthetic funds. DO NOT COPY.
pragma solidity ^0.8.24;

import {IQorePQC} from "../../interfaces/IQorePQC.sol";

/// @title CallerKeyVault - the "before"
/// @notice Uses post-quantum signatures and is still open to anyone: it verifies
/// against a public key THE CALLER SUPPLIES. Nonce, deadline, chain and contract
/// binding are all correct; the key's origin is the single mistake.
contract CallerKeyVault {
    IQorePQC internal constant PQC_VERIFY = IQorePQC(0x0000000000000000000000000000000000000a01);

    /// Meant to be the only account that can authorise a withdrawal.
    address public immutable guardian;
    uint256 public nonce;

    event Withdrawn(address indexed to, uint256 amount);

    error Expired();
    error BadNonce();
    error BadPqcSignature();
    error TransferFailed();

    constructor(address guardian_) payable {
        guardian = guardian_;
    }

    function withdrawalMessage(address to, uint256 amount, uint256 nonce_, uint256 deadline)
        public
        view
        returns (bytes memory)
    {
        return abi.encodePacked(
            "CallerKeyVault:withdraw:v1", block.chainid, address(this), to, amount, nonce_, deadline
        );
    }

    function withdraw(
        address payable to,
        uint256 amount,
        uint256 nonce_,
        uint256 deadline,
        bytes calldata pqPubkey,
        bytes calldata pqSig
    ) external {
        if (block.timestamp > deadline) revert Expired();
        if (nonce_ != nonce) revert BadNonce();
        // THE MISTAKE: nothing ties `pqPubkey` to `guardian`.
        if (!PQC_VERIFY.pqcVerify(pqPubkey, pqSig, withdrawalMessage(to, amount, nonce_, deadline))) {
            revert BadPqcSignature();
        }
        nonce = nonce_ + 1;
        emit Withdrawn(to, amount);
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
