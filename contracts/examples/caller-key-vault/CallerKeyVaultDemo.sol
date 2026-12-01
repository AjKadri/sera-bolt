// SPDX-License-Identifier: Apache-2.0
// Demo only. DO NOT COPY.
pragma solidity ^0.8.24;

import {CallerKeyVault} from "./CallerKeyVault.sol";

/// CallerKeyVault that can be refilled, so the demo page can drain it again.
contract CallerKeyVaultDemo is CallerKeyVault {
    constructor(address guardian_) payable CallerKeyVault(guardian_) {}

    receive() external payable {}
}
