# Sera Bolt

A drop-in post-quantum guard for QoreChain contracts. Work in progress.

**Testnet only** (`qorechain-diana`, EVM chain id 9800): the PQC precompiles are
not active on mainnet.

## Status

Milestone A0: a spike (`contracts/PQSpike.sol`) that calls `pqcKeyStatus`
(`0x…0a02`) and `pqcVerify` (`0x…0a01`) from a contract. It is not the library.

Run on testnet on 1 Dec 2026. Contract
`0x1bedfe614fe1941ee01bb537d67aee9e203c2da4`:

| Step | Result | Tx hash |
|---|---|---|
| Deploy | success | `0x498b923f4b8fb5287878de809e8a7cbe6619a0dc6611bd131c936a722eb64957` |
| `check` for a registered key (Femi) | passes, emits `PQCheckPassed` | `0x9dcff0be98b22fc5e79420126e2e83f5d8e70e0a3a6ecc116e0068ed4708611f` |
| `check` for an unregistered address | reverts, `PQKeyNotRegistered` | `0x6c379332fee1e01bd098ef33a0782c4cab6d18d70721d035e5d8577ce190410b` |

Return data and native-lane tx hashes are in [evidence/a0.json](evidence/a0.json).

## Run the spike

Needs Node.js 20+ and Foundry.

```sh
npm install
npm run accounts   # fresh testnet keys in .env; prints qor1 addresses to fund
npm run balances
npm run spike      # register keys, open a window, deploy, one pass and one fail
```

Public results (addresses and tx hashes) go to `evidence/a0.json`.

## Credits

- Scaffolded with [`create-qorechain-dapp`](https://github.com/qorechain/qorechain-sdk)
  (`evm-solidity` template, Apache-2.0).
- Key registration, EVM window handling and the precompile interface follow
  [qorechain/build-before-qday](https://github.com/qorechain/build-before-qday)
  (Apache-2.0), `workshop-2/01-qday-vault`.

## Licence

Apache-2.0. See [LICENSE](LICENSE).
