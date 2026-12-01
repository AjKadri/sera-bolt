# QoreChain bugs found while building Sera Bolt

Nothing here has been posted or reported publicly.

## 1. `eth_call` with any state override switches off the QoreChain precompiles

**Found:** 1 Dec 2026, `qorechain-diana` testnet, `https://evm-testnet.qore.host`,
around block 11,057,039. `web3_clientVersion` answers `Version dev ()`.

**Tx hashes:** none. This is a read-only RPC behaviour (`eth_call`), so no
transaction exists for it. Reproduction is below.

**What happens:** if an `eth_call` carries a state override, even one that only
sets the balance of an unrelated address, calls to `pqcKeyStatus` (`0x…0a02`) and
`rlConsensusParams` (`0x…0c01`) succeed and return empty data. Without the
override they return their normal output. The standard `sha256` precompile
(`0x02`) is not affected.

```sh
RPC=https://evm-testnet.qore.host
DATA=$(cast calldata "pqcKeyStatus(address)" 0x1111111111111111111111111111111111111111)
CALL="{\"to\":\"0x0000000000000000000000000000000000000a02\",\"data\":\"$DATA\"}"
# 160 bytes: (false, 0, 0x, false)
cast rpc --rpc-url $RPC eth_call "$CALL" latest
# 0x
cast rpc --rpc-url $RPC eth_call "$CALL" latest \
  '{"0x000000000000000000000000000000000000dEaD":{"balance":"0x1"}}'
```

**Expected:** an override of an unrelated account does not change which
precompiles are active.

**Impact:** simulations that use state overrides (viem `stateOverride`, some
gas-estimation and tx-preview tools) give wrong results for any contract that
uses these precompiles. A contract that does not check the return length would
read "success, no data". Mined transactions are not affected as far as tested.

**Not checked:** `pqcVerify` (`0x…0a01`) and the bridge (`0x…0901`) under an
override, `eth_estimateGas`, and whether upstream cosmos/evm behaves the same.

## 2. `eth_call` applies the `ecrecover` window rule; the docs say queries are unaffected

**Found:** 1 Dec 2026, testnet. **Severity:** low. It fails closed; the problem is
the mismatch with the documentation.

[EVM window reference, Permits](https://docs.qorechain.io/developer-guide/evm-window-reference#permits)
says "Queries and gas estimates are not affected" by the rule that gates
`ecrecover` for accounts with a PQC key. Observed: with no window open for the
signer, an `eth_call` returns the zero address for the signer's valid signature,
unless the call's `from` is the signer.

**Tx hash** of the matching mined behaviour:
`0xc5bbb22555a27bfcbefa0f9f7f879d08366a5f619e69d0cf4ee9c5cb03bd4ca6`.

```sh
RPC=https://evm-testnet.qore.host
PROBE=0xf336cce8c58ed783df64c74de07a56965183fb33
TX=0xc5bbb22555a27bfcbefa0f9f7f879d08366a5f619e69d0cf4ee9c5cb03bd4ca6
IN=$(cast tx $TX input --rpc-url $RPC)
cast call $PROBE --data $IN --rpc-url $RPC                      # zero address
cast call $PROBE --data $IN --rpc-url $RPC \
  --from 0x34349ec7Ce6FdB3deb122fad157f72DAd641BF50             # the signer
```

The second command's result assumes the signer has no window open, as at the time
of the test. The sentence in the docs may mean something narrower (for example,
that queries are not refused).

## Checked and not a bug

- **Receipts showing exactly half the gas limit** (400,000 on an 800,000 limit):
  the feemarket parameter `min_gas_multiplier` is 0.5
  (`GET /cosmos/evm/feemarket/v1/params`). See the README's gas section.
- **Empty-message verification:** `pqcVerify` now answers `false` for malformed
  input, including an empty message with a zero key. Rivet's reported rejection
  of valid empty-message signatures was fixed at block 10,654,800.
