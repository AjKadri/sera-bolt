# Responses to the QCAI audit

## Stage 1

Report: [qcai-stage1.pdf](qcai-stage1.pdf), 1 December 2026, setting Ethereum
(EVM/Solidity). Score **92**, risk **MEDIUM**, 3 findings, quantum readiness not
scored for this setting.

**Audited:** the library, the guard, `QDayVaultPQ` and `CallerKeyVaultGuarded`
at commit `06adb58`. The retrofitted checkout and passport registry were written
afterwards and are first audited in stage 2.

The report cites `OnlyPQ.sol`; the contract `OnlyPQ` is in
[contracts/PQGuard.sol](../contracts/PQGuard.sol).

| # | Severity | Finding | Verdict | Proof |
|---|---|---|---|---|
| 1 | High | Signer may be taken from calldata | **False positive** | `test_audit1_noGuardedContractAcceptsAnotherSigner` |
| 2 | Medium | Front-running around nonces | **False positive** | `test_audit2_frontRunnerOnlyExecutesTheSignedCall` |
| 3 | Low | Unbounded writes to `pqNonce` | **False positive** | `test_audit3_clearingNoncesWouldReopenReplay` |

No finding required a change to contract behaviour. The integrator rules behind
findings 1 and 2 were written into `OnlyPQ` and the README (commit `49e049c`).
Tests are in [test/AuditFindings.t.sol](../test/AuditFindings.t.sol).

### 1. High: signer from calldata

**Reason.** No guarded function has a `signer` argument. All eight `onlyPQ` uses
pass contract state:

| Contract | Signer | How it can change |
|---|---|---|
| `QDayVaultPQ`, `CallerKeyVaultGuarded` | `guardian` | never (`immutable`) |
| `CrossVmCheckoutPQ` (2 functions), `GasBench` | `owner` | never (`immutable`) |
| `PQAttestationPQ.setAssessor` | `owner` | never (set at construction) |
| `PQAttestationPQ.attest`, `revoke` | `assessor` | only by the owner's ML-DSA-87 signature |

The public key is read from `pqcKeyStatus(signer)`, and `signer` is part of the
signed digest.

**Proof.**
- `test_audit1_noGuardedContractAcceptsAnotherSigner`: an attacker with their
  own valid, registered key signs naming themselves; every guarded function
  refuses with `PQBadSignature` for its stored signer.
- `test_audit1_ownSignatureCannotBeAttributedToAnotherSigner`: where a test
  contract does take a signer argument, passing someone else's address with one's
  own signature is refused.

**The condition the finding describes is a real integrator trap.** Reading the
key from the registry is not enough on its own: with a calldata signer, an
attacker names themselves and passes with their own key
(`test_audit1_signerFromCalldata_letsAnyoneAuthoriseAsThemselves`). The library
cannot tell where an address came from, so this is documented as a rule.

### 2. Medium: front-running

**Reason.** A signature fixes the contract, function, arguments, value, nonce and
deadline. Someone who copies a pending call can only perform what the signer
authorised, once; the original then reverts with `PQReplay`. A lower nonce is
refused, and a failed attempt does not use the nonce. A time lock would change
none of this.

**Does the relayer's identity matter anywhere?** `msg.sender` is not signed. In
the guarded functions it is not used for any decision, payment or record:
- Both vaults pay the signed `to`.
- The original checkout recorded `msg.sender` as the buyer. The retrofit records
  the signer instead (`test_ok_signedOrderReachesTheBridgeOnce`, which relays
  from a stranger). That contract was written after stage 1.
- `PQAttestationPQ.claimBadge` uses `msg.sender` but is not guarded by a
  signature: a caller claims only their own badge.
- `CallerKeyVaultGuarded` has one argument outside the signature, the public key
  it ignores. Changing it changes nothing.

**Proof.** `test_audit2_frontRunnerOnlyExecutesTheSignedCall`,
`test_audit2_changingAnIgnoredArgumentChangesNothing`,
`test_attack_tamperedRecipient`, `test_attack_tamperedAmount`,
`test_attack_replayedSignature`, `test_attack_failedAttemptDoesNotBurnNonce`.

For integrators whose function does pay or credit the caller, binding it is a
rule: `test_audit2_unsignedCallerCanBeFrontRun` shows the mistake and
`test_audit2_signedCallerCannotBeFrontRun` the fix.

**Accepted limit.** One signature cannot be cancelled on its own. It stays usable
until its deadline or until its nonce is used; rotating the key also ends it.

### 3. Low: unbounded mapping

**Reason.** `pqNonce` holds one slot per signer, written only after that signer's
valid signature, and the writer pays for it. Nothing iterates over it, so its size
affects no call. Each guarded contract here has one or two possible signers at a
time.

The recommended clean-up would **create** a vulnerability: a reset nonce makes
every old signature valid again.

**Proof.** `test_audit3_oneStorageSlotPerSigner`,
`test_audit3_clearingNoncesWouldReopenReplay`.

## Stage 2

Run on 2 December 2026 on the wider scope: the library, the guard and all four
guarded contracts. Score 85, MEDIUM, 4 findings, all answered without a contract
change. See [findings-response-stage2.md](findings-response-stage2.md) and
[qcai-stage2.pdf](qcai-stage2.pdf).
