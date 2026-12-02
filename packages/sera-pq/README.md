# sera-pq

`OnlyPQ`, a drop-in guard for QoreChain contracts. Inherit it, add the `onlyPQ(...)`
modifier, and a function runs only with an ML-DSA-87 signature from the key its
signer registered and proved on chain.

- The public key comes from `pqcKeyStatus(signer)`, never from the caller, so an
  attacker's own valid key is refused.
- It fails closed: an inactive precompile or malformed answer reverts with a named
  error (`PQKeyNotRegistered`, `PQNoPossessionProof`, `PQBadSignature`, `PQReplay`,
  `PQExpired`, `PQPrecompileInactive`, ...).
- The signature is bound to the chain, the contract, the function, its arguments,
  the value sent, a per-signer nonce and a deadline.

QoreChain's post-quantum precompiles are active on the `qorechain-diana` testnet
(EVM chain id 9800). Costs about 183,000 extra gas per guarded call.

## Install

```sh
npm install sera-pq
```

Foundry needs a remapping so `sera-pq/` resolves to `node_modules`:

```toml
# foundry.toml
remappings = ["sera-pq/=node_modules/sera-pq/"]
```

Hardhat resolves it as it is.

## Use

```solidity
// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {OnlyPQ} from "sera-pq/contracts/PQGuard.sol";

contract Vault is OnlyPQ {
    address public immutable guardian = msg.sender;

    function withdraw(address payable to, uint256 amount, uint256 nonce, uint256 deadline, bytes calldata pqSig)
        external
        onlyPQ(guardian, keccak256(abi.encode(to, amount)), nonce, deadline, pqSig)
    {
        // your withdrawal logic
    }
}
```

The signer signs `pqDigest(signer, selector, argsHash, value, nonce, deadline)` with
ML-DSA-87. Three rules the library cannot enforce:

- Take `signer` from contract state or `msg.sender`, never from a free argument.
- Put every argument that matters into `argsHash`.
- `msg.sender` is not signed: if the function pays or credits the caller, put the
  intended address into `argsHash`.

## More

Tests, three retrofitted contracts, the attack matrix and an attack-it-yourself page:
https://github.com/AjKadri/sera-bolt

Licence: Apache-2.0.
