# QoreChain bugs found while building Sera Bolt

Each item below says whether it has been reported.

## 1. `eth_call` with any state override switches off the QoreChain precompiles

**Status:** Not reported.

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

## 2. The testnet explorer shows a reverted EVM transaction as "success"

**Status:** Reported: https://github.com/qorechain/qorechain-explorer/issues/1

**Found:** 1 Dec 2026, `qorechain-diana` testnet.

**Tx hash:** `0x485717e15ccb69cdb03d264774ad5db79459356c09c02484341a7f727fac83c7`
(a refused call in the attack matrix, block 11,062,267). The chain's receipt has
`status: 0x0`; the explorer page shows "Status: success".

**Impact:** anyone checking a refused call on the explorer is told it worked. The
README and the demo say so next to the transaction links.

## Checked and not a bug

- **Receipts showing exactly half the gas limit** (400,000 on an 800,000 limit):
  the feemarket parameter `min_gas_multiplier` is 0.5
  (`GET /cosmos/evm/feemarket/v1/params`). See the README's gas section.
- **Empty-message verification:** `pqcVerify` now answers `false` for malformed
  input, including an empty message with a zero key. Rivet's reported rejection
  of valid empty-message signatures was fixed at block 10,654,800.
