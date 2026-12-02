# Stage 2 responses to the QCAI audit

Report: `qcai-stage2.pdf`, 2 December 2026, setting Ethereum (EVM/Solidity).
Score **85**, risk **MEDIUM**, 4 findings, quantum readiness not scored for this
setting.

**Audited:** the library, the guard and all four guarded contracts
(`QDayVaultPQ`, `CallerKeyVaultGuarded`, `CrossVmCheckoutPQ`, `PQAttestationPQ`),
as one pasted file. The source has not changed since the testnet deployments.

The scope is wider than stage 1 (92), which covered the library, the guard and two
contracts. The two contracts added in stage 2 (the checkout and the registry) are
adaptations of other people's code, and two of the four findings point at lines that
come from the originals.

The report's line numbers (74, 57, 134) don't match the submitted source; each
finding is matched by what it describes.

| # | Severity | Finding | Verdict | Proof |
|---|---|---|---|---|
| 1 | High | `setAssessor` accepts the zero address | **False positive** | `test_stage2_1_setAssessorRefusesZeroEvenWithTheOwnersSignature` |
| 2 | Medium | Front-running around nonces | **False positive** (same as stage 1, finding 2) | `test_stage2_2_aThirdPartySubmitsFirst_theEffectIsExactlyTheSignedIntent` |
| 3 | Low | Unbounded loop in note validation | **False positive** | `test_stage2_3_noteLongerThan140IsRefusedBeforeTheLoopRuns` |
| 4 | Info | No standard ERC interfaces | **Not applicable** | none needed |

No finding required a change to contract code. Tests are in
[test/Stage2Findings.t.sol](../test/Stage2Findings.t.sol) (10 tests). The whole
suite is 72 tests.

## 1. High: zero address in `setAssessor`

**Reason.** The function already refuses it:

```solidity
require(newAssessor != address(0), "PQ: zero address");
```

This line is in `PQAttestationPQ.setAssessor`, and in the pasted file. It is also in
the original `PQAttestation.sol` (`contracts/examples/pq-passport/original/`), so it
is not part of our retrofit's diff either.

- **Who can call it:** only a call carrying the owner's ML-DSA-87 signature. The
  owner is set at construction and no function changes it.
- **The constructor** turns a zero `assessor_` into the deployer, as the original
  does, so the registry never starts with a zero assessor.
- **If a zero assessor could be set,** it would not escalate anything: address 0
  has no registered key, so `attest` and `revoke` would refuse every signature with
  `PQKeyNotRegistered`. The owner could replace it at any time.

**Proof.**
- `test_stage2_1_setAssessorRefusesZeroEvenWithTheOwnersSignature`: the owner signs
  a call naming address 0; it reverts with `PQ: zero address`, the assessor is
  unchanged and the nonce is not used.
- `test_stage2_1_constructorNeverLeavesAZeroAssessor`
- `test_stage2_1_onlyTheOwnersSignatureChangesTheAssessor`: no signature, and a
  stranger's own valid key, are both refused with `PQBadSignature`.
- `test_stage2_1_theOwnerCanAlwaysReplaceTheAssessor`

## 2. Medium: front-running and nonces

**Reason.** This is the same finding as stage 1, finding 2, now cited on the
`pqNonce` update. A signature fixes the contract, function, every argument, the
value sent, the nonce and the deadline. Someone who submits a pending call first can
only perform what the signer authorised, once.

- **The effect is exactly the signed intent.** The recipient receives the signed
  amount, the submitter receives nothing, and the owner's own copy of the same
  transaction then reverts with `PQReplay(signer, 0, 1)`.
- **Nonces are a counter, not a set of used values.** `nonce` must equal the
  signer's next value exactly. A lower one (already used) and a higher one (skipping
  ahead) are both refused with `PQReplay`. So a "lower nonce" cannot be used. A
  failed call does not use the nonce.
- **A third party cannot change an argument:** a different recipient, amount or
  deadline each fail with `PQBadSignature`.

A time lock would not change any of this, and a commitment scheme would add a
second transaction to every guarded call for no gain, because there is nothing for a
front-runner to take.

**Proof.**
- `test_stage2_2_aThirdPartySubmitsFirst_theEffectIsExactlyTheSignedIntent`
- `test_stage2_2_noncesAreSequential_neitherLowerNorHigherIsAccepted`
- `test_stage2_2_aThirdPartyCannotChangeAnyArgument`
- From stage 1: `test_audit2_frontRunnerOnlyExecutesTheSignedCall`,
  `test_audit2_unsignedCallerCanBeFrontRun`,
  `test_audit2_signedCallerCannotBeFrontRun`.

**Accepted limit, unchanged:** one signature cannot be cancelled on its own. It
stays usable until its deadline or until its nonce is used; rotating the key also
ends it.

## 3. Low: loop in `_checkNote`

**Reason.** The loop is already bounded. The length check comes first:

```solidity
if (n.length == 0 || n.length > 140) revert BadNote();
for (uint256 i; i < n.length; ++i) { ... }
```

- **Cap:** 140 bytes, checked before the loop. The loop runs at most 140 times.
- **Origin:** `_checkNote` is the original `CrossVmCheckout` code
  (`contracts/examples/cross-vm-checkout/original/`), unchanged by our retrofit.
- **Who pays:** the account that sends the transaction. The loop is reached only
  after the owner's signature has been verified, so a stranger cannot get a call to
  it at all.
- **Measured (Foundry, mock precompiles):** a 1-byte note costs 381,624 gas and a
  140-byte note 395,025, so the loop adds about 13,000 gas at its maximum.

The sender pays, and notes over 140 bytes are refused before the loop.

**Proof.**
- `test_stage2_3_noteLongerThan140IsRefusedBeforeTheLoopRuns`
- `test_stage2_3_aSignedMaximumNoteCostsALittleMore`
- `test_stage2_3_onlyTheOwnerCanEvenReachTheLoop`

## 4. Info: standard ERC interfaces

**Not applicable.** Nothing here is a token, a vault with shares or a registry that
other contracts are meant to read through a standard. The guard is a base contract
and none of the examples implements an ERC.
