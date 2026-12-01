/**
 * Real gas of a guarded call against the same call unguarded, on testnet.
 * Gas limits are kept close to the estimate: the chain charges at least half the
 * limit (feemarket `min_gas_multiplier` 0.5), which would hide the real figure.
 * Results go to evidence/gas.json.
 */
import { pqcSign } from "@qorechain/sdk";
import { encodeAbiParameters, encodeFunctionData, keccak256, parseAbiParameters, toBytes, toFunctionSelector, toHex, type Hex } from "viem";
import { account, artifact, evidenceFile, net, openWindow, publicClient, sleep, walletFor, windowStatus } from "./lib.js";

const { data, save } = evidenceFile("evidence/gas.json");
const deployer = await account("DEPLOYER");
const femi = await account("FEMI");
const wallet = walletFor(deployer);
const from = deployer.evm as Hex;

const w = await windowStatus(deployer);
if (!w.live || w.remainingTxs < 7n) {
  save({ windowTx: await openWindow(deployer, { blocks: 600n, maxTxs: 10n, maxValueUqor: 5_000_000n }) });
}

const { abi, bytecode } = artifact("GasBench");
let bench = data.bench as Hex | undefined;
if (!bench) {
  const hash = await wallet.deployContract({ abi, bytecode, args: [femi.evm], gas: 1_500_000n });
  bench = (await publicClient.waitForTransactionReceipt({ hash })).contractAddress!;
  save({ bench, benchDeployTx: hash });
  await sleep(3000);
}
const address = bench;

async function guardedArgs(by: bigint) {
  const nonce = (await publicClient.readContract({ address, abi, functionName: "pqNonce", args: [femi.evm] })) as bigint;
  const deadline = BigInt(Math.floor(Date.now() / 1000) + 3600);
  const selector = toFunctionSelector("guarded(uint256,uint256,uint256,bytes)");
  const argsHash = keccak256(encodeAbiParameters(parseAbiParameters("uint256"), [by]));
  const digest = (await publicClient.readContract({
    address, abi, functionName: "pqDigest", args: [femi.evm, selector, argsHash, 0n, nonce, deadline],
  })) as Hex;
  return [by, nonce, deadline, toHex(pqcSign(femi.pqc.secretKey, toBytes(digest)))] as const;
}

async function measure(label: string, fn: "unguarded" | "guarded", gasLimit?: bigint) {
  const args = fn === "unguarded" ? ([1n] as const) : await guardedArgs(1n);
  const calldata = encodeFunctionData({ abi, functionName: fn, args });
  const estimate = await publicClient.estimateGas({ account: from, to: address, data: calldata });
  const limit = gasLimit ?? (estimate * 12n) / 10n;
  const hash = await wallet.sendTransaction({ to: address, data: calldata, gas: limit });
  const r = await publicClient.waitForTransactionReceipt({ hash });
  if (r.status !== "success") throw new Error(`${label} reverted: ${hash}`);
  const row = { tx: hash, calldataBytes: (calldata.length - 2) / 2, estimateGas: estimate, gasLimit: limit, gasUsed: r.gasUsed };
  save({ [label]: row });
  console.log(`${label.padEnd(24)} estimate=${estimate}  limit=${limit}  gasUsed=${r.gasUsed}  tx ${hash}`);
  await sleep(3000);
}

const params = await (await fetch(`${net.rest}/cosmos/evm/feemarket/v1/params`)).json();
save({ minGasMultiplier: params.params.min_gas_multiplier });
console.log(`min_gas_multiplier = ${params.params.min_gas_multiplier}`);

await measure("unguarded", "unguarded");
await measure("guardedFirstUse", "guarded");
await measure("guarded", "guarded");
await measure("unguardedHighLimit", "unguarded", 800_000n);
await measure("guardedHighLimit", "guarded", 800_000n);
