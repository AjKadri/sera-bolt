# Sera Bolt

**QoreChain protects your transactions. Sera Bolt protects the signatures your contracts trust.**

A drop-in post-quantum guard for QoreChain contracts. Inherit `OnlyPQ`, add
`onlyPQ(...)`, and a function runs only with an ML-DSA-87 signature from the key
its owner registered on chain. Work in progress.

**Testnet only** (`qorechain-diana`, EVM chain id 9800): the PQC precompiles are
not active on mainnet.

## Use it

```solidity
contract Vault is OnlyPQ {
    function withdrawWithSig(address payable to, uint256 amount, uint256 nonce, uint256 deadline, bytes calldata pqSig)
        external
        onlyPQ(owner, keccak256(abi.encode(to, amount)), nonce, deadline, pqSig)
    {
        _pay(to, amount);
    }
}
```

The signer signs `pqDigest(signer, selector, argsHash, value, nonce, deadline)`.
Two rules for integrators: take `signer` from contract state or `msg.sender`,
never from a free argument; and put every argument that matters into `argsHash`.

Concretely, retrofitting a function is one inheritance plus one modifier; the
function gains `nonce`, `deadline` and `pqSig` arguments and callers sign with
ML-DSA-87. Each guarded call costs about **183,000 gas** more than the same call
unguarded ([Gas](#gas)).

## What it handles

| Pitfall | Refused with |
|---|---|
| Public key supplied by the caller (an attacker's own key verifies) | key is read from the registry; `PQBadSignature` |
| No key registered, or revoked | `PQKeyNotRegistered` |
| Key registered without proof of possession | `PQNoPossessionProof` |
| Not ML-DSA-87 | `PQWrongAlgorithm` |
| Inactive precompile (success with empty data) | `PQPrecompileInactive` |
| Precompile call fails | `PQPrecompileFailed` |
| Replay | `PQReplay` |
| Other contract, chain, function, arguments or QOR value | `PQBadSignature` |
| Old signature after the key is rotated | `PQBadSignature` |
| Expired signature | `PQExpired` |
| Empty message (rejected by `pqcVerify` before block 10,654,800, reported by [Rivet](https://github.com/Megacollins/rivet)) | never sent: always 32 bytes |

## Why signatures need their own guard

QoreChain admits an EVM transaction only inside a window opened with the
sender's post-quantum key. Since v3.2.8, `ecrecover` is gated too: for an account
with a PQC key it succeeds only while **that account's** window admits the
verifying contract.

That gate decides *when* an ECDSA signature is accepted, not *how strong* it is.
Inside the window, the contract still trusts ECDSA alone, and whoever holds the
key can sign and submit from their own account. The window's transaction and
value limits do not bound it. Checked on testnet (probe contract
`0xf336cce8c58ed783df64c74de07a56965183fb33`, a different account submitting a
signature by the owner):

| Owner's window | `ecrecover` in the mined tx | Tx hash |
|---|---|---|
| none | zero address | `0xc5bbb22555a27bfcbefa0f9f7f879d08366a5f619e69d0cf4ee9c5cb03bd4ca6` |
| open, not listing the contract | zero address | `0xe109b7b248d5db3b10829f5dc8cc8cd275c1c8c3dfa7f7a2300704d7585b09aa` |
| open, listing it, limited to 1 tx and 1 uqor | the owner | `0xed486f0de95ae05f54028d28a180dd92afcc0d78793e70ea65e7c7a449592352` |

The window also stops counting for signatures once its transactions are used up.
With a window of 1 transaction, limited to the probe (the shape QoreX documents
for the window it opens per transaction):

| When another account submits the owner's signature | Accepted | Tx hash |
|---|---|---|
| before the owner's one transaction | yes | `0xf499ee3b724e194ea93fa6f763d543dba9910297ef1151165f41fd92a64197e2` |
| again, still before it | yes | `0xd9113150f9784efcb871115e1699f42a7c36290277553da9de1223006622e105` |
| after it | no | `0xdf65d7e215f19b7f20269d032643b43922b0c3496b7c7c8feca4c8423dbdef87` |

So the exposure depends on how the window was opened.
[QoreX's per-transaction window](https://docs.qorechain.io/qorex/security-and-recovery#per-transaction-windows)
is one transaction, about ten minutes, limited to the contracts called, which
leaves little room: this is a strong default. A longer or wider window, such as
one opened by hand for "any contract", leaves a stolen key more room. Data:
[evidence/qorex-window.json](evidence/qorex-window.json).

The docs describe this rule in
[EVM window reference](https://docs.qorechain.io/developer-guide/evm-window-reference#permits).

## Gas

Measured on testnet with [GasBench](contracts/examples/bench/GasBench.sol): one
storage update with and without the guard.

| Call | `eth_estimateGas` | Receipt `gasUsed` |
|---|---|---|
| Unguarded | 26,569 | 26,569 |
| Guarded, signer's first use | 226,217 | 226,217 |
| Guarded | 209,369 | 209,369 |

The guard adds about **183,000 gas** per call. That includes the 4,627-byte
signature in calldata, the key lookup, `pqcVerify` and the nonce write.

**Keep the gas limit close to the estimate.** The chain charges at least half the
limit (feemarket `min_gas_multiplier` = 0.5, a chain parameter): with an 800,000
limit both calls above report 400,000. Transaction hashes are in
[evidence/gas.json](evidence/gas.json).

## Key rotation

The guard reads the current key on every call and keeps no copy. The chain also
refuses to return to a retired key (code 232, tx
`321FDD1DA0E0945E0ADD13EF173F366F57F8919CFCD0C766D1981A64D744B890`). A contract
that keeps its own list of revoked keys should still remember every one, not just
the last (a gap Rivet found and fixed in its registry). The test for this is
defence in depth: the chain's rule already blocks the path today.

## Test

Needs Node.js 20+ and Foundry.

```sh
git submodule update --init
npm install
forge test                  # 40 tests
npm run test:without-guard  # the same attacks with the guard removed must fail
```

ML-DSA-87 keys and signatures are real, made and checked through `vm.ffi`; the
two precompiles are stood in by mocks, because Foundry's EVM does not have them.
To test your own retrofit, inherit
[PQTest](contracts/testing/PQTest.sol).

| Suite | What it shows |
|---|---|
| [AttackMatrix](test/AttackMatrix.t.sol) | each attack refused; each fails with the `onlyPQ` line removed |
| [QDayVault](test/QDayVault.t.sol) | a stolen ECDSA key drains the ECDSA vault, not the guarded one |
| [Pitfalls](test/Pitfalls.t.sol) | hand-written guards with one mistake each, and the attack that gets through |
| [Kit](test/Kit.t.sol) | the mocks answer like the testnet precompiles |

## A0 spike

[PQSpike](contracts/PQSpike.sol) was the first call to `pqcKeyStatus` and
`pqcVerify` from a contract.

Run on testnet on 1 Dec 2026. Contract
`0x1bedfe614fe1941ee01bb537d67aee9e203c2da4`:

| Step | Result | Tx hash |
|---|---|---|
| Deploy | success | `0x498b923f4b8fb5287878de809e8a7cbe6619a0dc6611bd131c936a722eb64957` |
| `check` for a registered key (Femi) | passes, emits `PQCheckPassed` | `0x9dcff0be98b22fc5e79420126e2e83f5d8e70e0a3a6ecc116e0068ed4708611f` |
| `check` for an unregistered address | reverts, `PQKeyNotRegistered` | `0x6c379332fee1e01bd098ef33a0782c4cab6d18d70721d035e5d8577ce190410b` |

Return data and native-lane tx hashes are in [evidence/a0.json](evidence/a0.json).

```sh
npm run accounts   # fresh testnet keys in .env; prints qor1 addresses to fund
npm run balances
npm run spike
```

## Credits

- Scaffolded with [`create-qorechain-dapp`](https://github.com/qorechain/qorechain-sdk)
  (`evm-solidity` template, Apache-2.0).
- The `QDayVault` examples are modelled on the workshop vault; key registration,
  EVM window handling and the precompile interface follow
  [qorechain/build-before-qday](https://github.com/qorechain/build-before-qday)
  (Apache-2.0), `workshop-2/01-qday-vault`.

- Two edge cases come from public findings by
  [Rivet](https://github.com/Megacollins/rivet) (MIT). No code was copied.

## Licence

Apache-2.0. See [LICENSE](LICENSE).
