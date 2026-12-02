# Sera Bolt

**Using post-quantum signatures isn't the same as being safe. Sera Bolt makes the safe way the default.**

A drop-in guard for QoreChain contracts. Inherit `OnlyPQ`, add `onlyPQ(...)`, and
a function runs only with an ML-DSA-87 signature from the key its signer
registered and proved on chain.

**Live: [serabolt.ajkadri.dev](https://serabolt.ajkadri.dev)** · **[Attack it yourself](https://serabolt.ajkadri.dev/demo)** · **[Demo video](https://youtu.be/yuXS2HS-A_g)** · testnet only (`qorechain-diana`) · no wallet needed

## Category requirements

| Requirement | Evidence |
|---|---|
| **Scoped EVM window** | Contracts were deployed under an unscoped window, then guarded calls went through windows with `allowed_targets`. Exactly the three retrofits: relay window [`AA8AC884…`](https://explore.qore.network/tx/AA8AC884218338DF9BE40FDCBDA62E6AD009858F6A8E2F520569C8B3B39EF9B5?network=testnet), owner window [`B0819A96…`](https://explore.qore.network/tx/B0819A962C2DF8ECA9AD646105AB785887E4AFEE46398562C0E7AED1E8C853E8?network=testnet). The attack-matrix contracts: [`A662D794…`](https://explore.qore.network/tx/A662D794BF46CD9621D55FBE2C8C49152A8FAA76B2707A1F32D3983E4F622F92?network=testnet). Accounts: relay `qor147696fypqk655ghhupny8khczxpt8nkjslg8pq`, owner `qor1xs6fa37wdldnm6cj97k32lmjmttyr06s2uyt9u`, attacker `qor1mgqxzka8yzyy6eeuxvesqv2dnwzxjfu32l7jcz`. Read-backs in [evidence/a5.json](evidence/a5.json) |
| **pqcVerify** (and `pqcKeyStatus`) | [PQPrecompiles.sol, `pqcVerify` call](contracts/PQPrecompiles.sol#L53) and [`pqcKeyStatus` call](contracts/PQPrecompiles.sol#L34), on every guarded call. Accepted: [`0xd45cf8c4…`](https://explore.qore.network/tx/0xd45cf8c4defc7c8cb96888e89aa6e6e7e46176d3a471a270ae9cc27e72bc1ded?network=testnet). Refused: [`0x99ac8545…`](https://explore.qore.network/tx/0x99ac85454eb5dfe4811241284cf5591efbca759199102f589a07de6d333d4132?network=testnet) |
| **Two-stage QCAI audit** | [`audits/qcai-stage1.pdf`](audits/qcai-stage1.pdf) (92) · [`audits/qcai-stage2.pdf`](audits/qcai-stage2.pdf) (85) · responses: [stage 1](audits/findings-response.md), [stage 2](audits/findings-response-stage2.md). Every finding answered; none needed a contract change |
| **Foundry tests** | 72 tests in [test/](test), including the [attack matrix](test/AttackMatrix.t.sol) and one suite per retrofit; [CI runs](https://github.com/AjKadri/sera-bolt/actions). With the guard removed, all 33 attack tests fail |

## Check the claim in 2 minutes

**Claim:** a contract that already uses post-quantum signatures can still be
drained, and the same contract behind `OnlyPQ` refuses the same attacker.

1. **Run the story.** Open [the demo](https://serabolt.ajkadri.dev/demo):
   **Fill the vault**, **Drain the vault**, **Attack the guarded vault**, **Try
   four tricks**. One vault is drained; the guarded ones refuse every attack,
   each a mined transaction.
2. **See a recorded drain.** The attacker's own key empties the naive vault:
   [`0xe714446c…`](https://explore.qore.network/tx/0xe714446c33869af8de08fd2d8ea25bbd3739786906b49a7c74fcbcca211c4544?network=testnet) (1 → 0 QOR).
3. **See the same call refused.** The identical calldata sent to the guarded vault:
   [`0x22c4a50d…`](https://explore.qore.network/tx/0x22c4a50d2c19c3311f23b91d55e91559b428ca0dcf69c5040f83b8fa2d70eea9?network=testnet). Its receipt status is `0x0`:

   ```sh
   curl -s https://evm-testnet.qore.host -H 'content-type: application/json' -d '{"jsonrpc":"2.0","id":1,"method":"eth_getTransactionReceipt","params":["0x22c4a50d2c19c3311f23b91d55e91559b428ca0dcf69c5040f83b8fa2d70eea9"]}'
   ```

   Refused calls are mined and reverted (EVM receipt status 0x0). The explorer may still show 'success' for them; we've reported this ([qorechain-explorer #1](https://github.com/qorechain/qorechain-explorer/issues/1)).
4. **Run the tests.** Needs Node.js 20+ and Foundry:

   ```sh
   git clone --recurse-submodules https://github.com/AjKadri/sera-bolt && cd sera-bolt && npm install
   forge test                  # 72 pass
   npm run test:without-guard  # with the guard removed, all 33 attack tests fail
   ```
5. **Read the audit.** QCAI, two stages:
   [stage 1](audits/qcai-stage1.pdf) (92) and [stage 2](audits/qcai-stage2.pdf) (85),
   with a response to every finding: [stage 1](audits/findings-response.md),
   [stage 2](audits/findings-response-stage2.md).

## Install

With npm ([`sera-pq`](packages/sera-pq): the guard, the precompile library and the
interface, nothing else):

```sh
npm install sera-pq
```

```solidity
import {OnlyPQ} from "sera-pq/contracts/PQGuard.sol";
```

Foundry needs one remapping in `foundry.toml`: `remappings = ["sera-pq/=node_modules/sera-pq/"]`.

Or with Foundry alone:

```sh
forge install AjKadri/sera-bolt
```

```solidity
import {OnlyPQ} from "sera-bolt/PQGuard.sol";
```

with `remappings = ["sera-bolt/=lib/sera-bolt/contracts/"]` in `foundry.toml`. Both
routes compile the complete example in [packages/sera-pq/README.md](packages/sera-pq/README.md#use)
in a fresh Foundry project. The precompiles are active on the `qorechain-diana`
testnet only.

## Use it

```solidity
// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {OnlyPQ} from "sera-pq/contracts/PQGuard.sol"; // or "sera-bolt/PQGuard.sol" with forge install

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

Retrofitting a function is one inheritance plus one modifier; the function gains
`nonce`, `deadline` and `pqSig` arguments and callers sign with ML-DSA-87. Each
guarded call costs about **183,000 gas** more than the same call unguarded
([Gas](#gas)).

The signer signs `pqDigest(signer, selector, argsHash, value, nonce, deadline)`.
Three rules for integrators, which the library cannot enforce:

- Take `signer` from contract state or `msg.sender`, never from a free argument.
- Put every argument that matters into `argsHash`.
- `msg.sender` is not signed: if the function pays or credits the caller, put the
  intended address into `argsHash`.

A signature stays usable until its deadline or until its nonce is used, so keep
deadlines short.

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

## One mistake is enough

[CallerKeyVault](contracts/examples/caller-key-vault/CallerKeyVault.sol) uses
ML-DSA-87, a nonce, a deadline and chain and contract binding. It makes one
mistake: it verifies against a public key the caller supplies. The attacker signs
with **their own** valid key, from their own account, and takes the money. No
stolen key, no window of the owner's.

[The guarded version](contracts/examples/caller-key-vault/CallerKeyVaultGuarded.sol)
takes the key from the chain's registry ([diff](docs/diffs/caller-key-vault.diff)).
It still has the public-key argument **only so that identical bytes can be sent to
both vaults. The argument is ignored** and never read; a real retrofit would
remove it.

| On testnet, 1 Dec 2026 | Result | Tx hash |
|---|---|---|
| Before: attacker's own key | **drained**, 1 → 0 QOR | `0xe714446c33869af8de08fd2d8ea25bbd3739786906b49a7c74fcbcca211c4544` |
| After: the identical calldata | refused, `PQBadSignature` | `0x22c4a50d2c19c3311f23b91d55e91559b428ca0dcf69c5040f83b8fa2d70eea9` |
| After: attacker signs exactly what the guarded vault expects | refused, `PQBadSignature` | `0x389d99bfe506bde4da3a22aefeca84c0d990195eee190ae1f61ed0f705cd2b4d` |

Before `0x36f078a2874251af03c6dbb7e351f2aab4ee8468`, after `0xe0c5e09d0a32b02e2060428c7e45503b5f6cc3aa`.

## Attack matrix on testnet

Nine attacks, each a mined transaction that reverted. Eight run against the
official workshop `QDayVault` retrofitted with Sera Bolt
([source](contracts/examples/qday-vault/QDayVaultPQ.sol),
[diff](docs/diffs/retrofit-1-qday-vault.diff)), at `0xe3a872dd812eeb3890eb3e118636e2e165154591`;
the ninth runs against the guarded caller-key vault. The control row succeeds on purpose.

| Attack | Refused with | Tx hash |
|---|---|---|
| ECDSA signature only | `PQBadSignature` | `0x66e892762446d239d1bc778805cd8cb5f59a345d330c751ea43602f62cfc2119` |
| Attacker's own valid ML-DSA key and signature | `PQBadSignature` | `0x99ac85454eb5dfe4811241284cf5591efbca759199102f589a07de6d333d4132` |
| Signer with no registered key ¹ | `PQKeyNotRegistered` | `0xdaf21089e0f3f811b4f7fe66567cb3762ccb43714a90204e15d63557cf58b71b` |
| Key registered without proof of possession ¹ | `PQNoPossessionProof` | `0xd50e8b28757b894f46f84ba3637311a25180ac48cc46c472ba3b909a8bf8295a` |
| Expired signature | `PQExpired` | `0x485717e15ccb69cdb03d264774ad5db79459356c09c02484341a7f727fac83c7` |
| Owner's signature for another contract | `PQBadSignature` | `0x878d360b9550d532ac2d392c5f8504199ce9f1e6d3d0acb39ef626c2629db9c3` |
| Owner's signature for another chain (9801) | `PQBadSignature` | `0xf0c839e6c79171d87d188205d24b7463e00115fe9f35c6c31c54247f2f116ae0` |
| Replay of a withdrawal that succeeded | `PQReplay` | `0x4feed569483b51003d89ef980162a4db488dbec5d70df35695f604ebd46487a2` |
| Attacker's own key, signed for the guarded caller-key vault ² | `PQBadSignature` | `0x389d99bfe506bde4da3a22aefeca84c0d990195eee190ae1f61ed0f705cd2b4d` |
| *Control: the owner's signature, submitted by a relay* | *succeeds, 1 → 0.5 QOR* | `0xd45cf8c4defc7c8cb96888e89aa6e6e7e46176d3a471a270ae9cc27e72bc1ded` |

¹ A second copy of the same vault whose guardian is such an account
(`0xda3b1942cd74869f63d275fa504c34a2928f78f9`, `0x1bb4098266eba0ef501aab13309c83b93f13ce2b`).

² `CallerKeyVaultGuarded` at `0xe0c5e09d0a32b02e2060428c7e45503b5f6cc3aa`. The same
call drains the naive vault at `0x36f078a2874251af03c6dbb7e351f2aab4ee8468`; see
[One mistake is enough](#one-mistake-is-enough).


Contracts were deployed under an unscoped window (contract creation needs one).
Every call afterwards, attacker's and relay's, went through a window whose
`allowed_targets` lists only the six demo contracts.

### Secondary row: a stolen ECDSA key

**Requires a window Femi opened by hand.** QoreX's automatic windows are
scoped and close after one transaction. Femi opens one that allows any contract. The
attacker signs an EIP-712 order with Femi's stolen ECDSA key and submits it from
their own account.

| | Result | Tx hash |
|---|---|---|
| [ECDSA vault](contracts/examples/qday-vault/QDayVaultECDSA.sol) | **drained**, 1 → 0 QOR | `0x9c8d6d2e1fa885408179c33aa65c4c42cd9d427d6c018e25a01fb7bbc570efa8` |
| Retrofitted vault, identical calldata | refused, `PQBadSignature` | `0x1b4b7e7bcc0d342dde6c24443e7d1a327c01527e746fdd08296bfb26c93e5a58` |

Addresses, windows and all hashes: [evidence/a2.json](evidence/a2.json).

## Three retrofits

| Contract | Diff | On testnet |
|---|---|---|
| Official workshop `QDayVault` | [diff](docs/diffs/retrofit-1-qday-vault.diff) | the attack matrix above |
| Official workshop cross-VM checkout | [diff](docs/diffs/retrofit-2-cross-vm-checkout.diff) | `0x032ed1f1ec46a3544ab68ea4ece8e4c6eb2683ab` |
| [PQ Passport](https://github.com/Klowor2002/pq-passport) registry | [diff](docs/diffs/retrofit-3-pq-passport.diff) | `0xf9516b2466818f62f79e21208e525ead75cdfed2` |

PQ Passport is an **adoption example**: its classical assessor role is that
project's design, not a bug.

| Case | Result | Tx hash |
|---|---|---|
| Checkout: owner's signed order | succeeds, one Native receipt written | `0xe9f2dc4a46523fb559f47f9b29965cfbece9eeb5b3664a8a29f00c0b942deaa8` |
| Checkout: a stranger's ML-DSA key | `PQBadSignature` | `0x5054f404ad88030c457edf2d9170abf38e9a446f3b0d3291fc60b6451836495a` |
| Checkout: owner's ECDSA key only | `PQBadSignature` | `0x8371a20f42c18ce10b57f4052fac58b9ba03a471057f3bea390af99e3796777a` |
| Checkout: signed order that fails after the bridge call | `EvmSideFailed`, no receipt, nonce kept | `0x61371144420a594d8e1f6eeb24a89ce270610ebeb36de4ad3af9e8e700fab158` |
| Checkout: replay | `PQReplay` | `0x163301bef32d011000a00e388ca19bfe217f339e6d3d6341aaed22dc5cc3c90b` |
| Passport: assessor's signed attestation | succeeds | `0x0ea0716439177ce176f9e0b5526af3184b6b0370d59f67e00f165af92ec855a0` |
| Passport: a stranger's ML-DSA key | `PQBadSignature` | `0x5faf20b9f5e8fb75d3359c874bfa8f43418f2d52942946701233548eb2d21525` |
| Passport: assessor's ECDSA key only | `PQBadSignature` | `0xfab785069a2a5c58bca4fbed630e0b215fb8e9cce306a7d8b2a884f63caa7104` |
| Passport: owner's ECDSA key only | `PQBadSignature` | `0x9f5a9f1f04fa975ebf5a8ea652299d59addc8c28e284bde46aed20ae3480cdd5` |
| Passport: replay | `PQReplay` | `0x4f23ced007b5a11019a59866eb15231b0030206652ffd16be0e627d864b2aeb5` |

These calls went through windows whose `allowed_targets` is exactly the three
retrofitted contracts. Refused calls are mined with receipt status 0x0. Data:
[evidence/a5.json](evidence/a5.json).

## What QoreChain already does

QoreChain has strong chain-level defences, and Sera Bolt does not replace them:

- **EVM windows.** An EVM transaction is admitted only inside a window opened with
  the sender's post-quantum key.
- **The `ecrecover` gate (v3.2.8).** For an account with a PQC key, `ecrecover`
  succeeds only while that account's own window admits the verifying contract.
  Without such a window, a stolen ECDSA key cannot forge a permit or order.
- **QoreX's per-transaction windows.** For a dApp transaction, QoreX documents a
  window for one transaction, about ten minutes,
  [limited to the contracts called](https://docs.qorechain.io/qorex/security-and-recovery#per-transaction-windows).

Sera Bolt covers a different layer: **mistakes inside the contract**. No window
stops a contract that trusts a caller-supplied key, accepts an unproven key, reads
an empty precompile answer as success, or lets a signature be replayed.

For contracts that still rely on ECDSA signatures, the gate decides *when* a
signature is accepted, not how strong it is. The measurements:

Checked on testnet (probe contract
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

Data:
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
forge test                  # 72 tests
npm run test:without-guard  # the same attacks with the guard removed must fail
```

ML-DSA-87 keys and signatures are real, made and checked through `vm.ffi`; the
two precompiles are stood in by mocks, because Foundry's EVM does not have them
(nor the `ecrecover` gate). To test your own retrofit, inherit
[PQTest](contracts/testing/PQTest.sol).

| Suite | What it shows |
|---|---|
| [CallerKeyVault](test/CallerKeyVault.t.sol) | an attacker's own key drains the caller-key vault, not the guarded one |
| [AttackMatrix](test/AttackMatrix.t.sol) | each attack refused; each fails with the `onlyPQ` line removed |
| [QDayVault](test/QDayVault.t.sol) | a stolen ECDSA key drains the ECDSA vault, not the guarded one |
| [Pitfalls](test/Pitfalls.t.sol) | hand-written guards with one mistake each, and the attack that gets through |
| [CrossVmCheckout](test/CrossVmCheckout.t.sol), [PQPassport](test/PQPassport.t.sol) | retrofits 2 and 3, including the guard around a bridge call |
| [AuditFindings](test/AuditFindings.t.sol) | the integrator traps raised by the AI audit |
| [Stage2Findings](test/Stage2Findings.t.sol) | the four findings in the second audit report, each answered by a test |
| [Kit](test/Kit.t.sol) | the mocks answer like the testnet precompiles |

`npm run a2` repeats the testnet run with the accounts in `.env`.

## The live page

[serabolt.ajkadri.dev](https://serabolt.ajkadri.dev) explains the guard, and
[/demo](https://serabolt.ajkadri.dev/demo) runs the attacks against
the deployed contracts, as free simulations or as mined transactions, and shows
each receipt status read from the chain. The server ([site/](site)) holds only
the attacker's testnet key; the refused calls are signed in advance, so the
owner's keys are never on it. Sending is rate limited, with a kill switch. The
page's "before" vault is [CallerKeyVaultDemo](contracts/examples/caller-key-vault/CallerKeyVaultDemo.sol),
the same flawed vault made refillable.

```sh
npm run site:fixtures   # sign the attacks and write site/fixtures.json
npm run site:dev        # needs the ATTACKER_* keys in .env
npm run site:build      # one bundled file in site/dist
```

## Limitations

- **Testnet only.** The PQC precompiles are not active on mainnet.
- **Assumes a registered, proven key.** The signer needs an ML-DSA-87 key
  registered with a proof of possession.
- **Integrator rules the library cannot enforce:** take `signer` from contract
  state or `msg.sender`; put every argument that matters into `argsHash`;
  `msg.sender` is not signed.
- **Not "one line".** One inheritance plus one modifier; the function gains
  `nonce`, `deadline` and `pqSig` arguments and callers sign with ML-DSA-87. A
  busy function can hit "stack too deep" and need its body moved into an internal
  function.
- **Cost.** About 183,000 extra gas per guarded call.
- **No single-signature cancel.** A signature stays usable until its deadline or
  until its nonce is used; rotating the key also ends it.
- **Tests use mocks** for the two precompiles (signatures are real). The mocks do
  not model the chain's `ecrecover` window gate.
- **The ECDSA demo row** requires a window the owner opened by hand.
- **Not a formal audit.** QCAI is an AI review, and its scores vary between runs.
  Known precompile pitfalls are covered as of 2 December 2026.
- **The demo server** holds the attacker's testnet key. Sending is rate limited
  and can be switched off; simulation and recorded transactions remain.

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

- How AI was used to build this, including the mistakes: [AI_USAGE.md](AI_USAGE.md).
- Scaffolded with [`create-qorechain-dapp`](https://github.com/qorechain/qorechain-sdk)
  (`evm-solidity` template, Apache-2.0).
- The `QDayVault` examples are modelled on the workshop vault; key registration,
  EVM window handling and the precompile interface follow
  [qorechain/build-before-qday](https://github.com/qorechain/build-before-qday)
  (Apache-2.0), `workshop-2/01-qday-vault`.
- Two edge cases come from public findings by
  [Rivet](https://github.com/Megacollins/rivet) (MIT). No code was copied.
- `contracts/examples/qday-vault/original/` is an unmodified copy of the
  workshop `QDayVault`; `CallerKeyVault` is our deliberately flawed variant of it.
- Retrofit 2 starts from the workshop `CrossVmCheckout` (MIT header); retrofit 3
  from `PQAttestation` in [Klowor2002/pq-passport](https://github.com/Klowor2002/pq-passport)
  (MIT, its licence is kept beside the copy).

## Licence

Apache-2.0. See [LICENSE](LICENSE).
