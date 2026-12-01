/**
 * A5 on testnet: retrofits 2 (cross-VM checkout) and 3 (PQ Passport). Every call
 * after deployment goes through a window whose `allowed_targets` is exactly the
 * three retrofits. Does not touch the ATTACKER account (the live page uses it)
 * or the state of retrofit 1 (the page's attacks are signed for its nonce).
 *
 * Re-runnable: finished steps are recorded in evidence/a5.json and skipped.
 */
import { closeEvmWindowMsg, generatePqcKeypair, pqcSign, type UnifiedAccount } from "@qorechain/sdk";
import {
  encodeAbiParameters, encodeFunctionData, keccak256, parseAbiParameters, toBytes, toFunctionSelector, toHex,
  type Abi, type Hex,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";
import {
  account, artifact, broadcast, evidenceFile, net, openWindow, publicClient, sleep, walletFor, windowStatus,
} from "./lib.js";

const RECEIPTS = "qor1xjayq5ev55tkzpml9klxwyshr7gdrha0nurha9jhm0f0gdckksgs3gltw8";
const { data, save } = evidenceFile("evidence/a5.json");
data.txs ??= {};
data.contracts ??= {};
const vaultPQ = evidenceFile("evidence/a2.json").data.contracts.vaultPQ.address as Hex;

const deployer = await account("DEPLOYER");
const femi = await account("FEMI");
const relay = deployer.evm as Hex;
const owner = femi.evm as Hex;
const deadline = BigInt(Math.floor(Date.now() / 1000) + 7 * 24 * 3600);

const checkout = artifact("CrossVmCheckoutPQ");
const passport = artifact("PQAttestationPQ");
const allErrors = [...checkout.abi, ...passport.abi].filter((x: any) => x.type === "error") as any[];

// ---- deploy (unscoped window) ----
async function deploy(key: string, name: string, art: { abi: Abi; bytecode: Hex }, args: unknown[]) {
  if (data.contracts[key]) return data.contracts[key].address as Hex;
  const w = await windowStatus(deployer);
  if (!w.live || w.remainingTxs < 2n || (w as any).allowedTargets?.length) {
    await openWindow(deployer, { blocks: 600n, maxTxs: 4n, maxValueUqor: 3_000_000n });
  }
  const hash = await walletFor(deployer).deployContract({ abi: art.abi, bytecode: art.bytecode, args, gas: 2_000_000n });
  const r = await publicClient.waitForTransactionReceipt({ hash });
  if (r.status !== "success") throw new Error(`${name} deploy failed ${hash}`);
  data.contracts[key] = { name, address: r.contractAddress, deployTx: hash };
  save({});
  console.log(`deployed ${name.padEnd(20)} ${r.contractAddress}  ${hash}`);
  await sleep(3000);
  return r.contractAddress!;
}
const shop = await deploy("checkout", "CrossVmCheckoutPQ", checkout, [RECEIPTS, owner]);
const registry = await deploy("passport", "PQAttestationPQ", passport, [owner]);
const targets = [vaultPQ, shop, registry];

// ---- the scoped windows: exactly the three retrofits ----
async function scoped(label: string, acc: UnifiedAccount, maxTxs: bigint, maxValueUqor: bigint) {
  const tx = await openWindow(acc, { blocks: 900n, maxTxs, maxValueUqor, allowedTargets: targets });
  const view = await (await fetch(`${net.rest}/cosmos/auth/v1beta1/accounts/${acc.cosmos}`)).ok;
  const window = await (await fetch(`${net.rest}/qorechain/pqc/v1/evm_window/${acc.cosmos}`)).json();
  save({ [label]: { tx, qor1: acc.cosmos, onChain: window, accountFound: view } });
  console.log(`${label}: ${tx}`);
  await sleep(3000);
}

function errorOf(e: any): string {
  const raw = e.walk?.((x: any) => x.data)?.data;
  const hex: string | undefined = typeof raw === "string" ? raw : raw?.data;
  const hit = allErrors.find((x) => hex?.startsWith(toFunctionSelector(`${x.name}(${x.inputs.map((i: any) => i.type).join(",")})`)));
  return hit?.name ?? e.shortMessage ?? "unknown";
}

async function attempt(label: string, from: UnifiedAccount, to: Hex, calldata: Hex, expect: string, gas = 400_000n) {
  if (data.txs[label]) return;
  let predicted = "success";
  try {
    await publicClient.call({ account: from.evm as Hex, to, data: calldata });
  } catch (e) {
    predicted = errorOf(e);
  }
  if (predicted !== expect) throw new Error(`${label}: eth_call says ${predicted}, expected ${expect} (nothing sent)`);
  const hash = await walletFor(from).sendTransaction({ to, data: calldata, gas });
  const r = await publicClient.waitForTransactionReceipt({ hash });
  data.txs[label] = { tx: hash, status: r.status, result: predicted, to, from: from.cosmos, block: r.blockNumber, gasUsed: r.gasUsed };
  save({});
  console.log(`${label.padEnd(34)} ${r.status.padEnd(8)} ${predicted.padEnd(18)} ${hash}`);
  if (r.status !== (expect === "success" ? "success" : "reverted")) throw new Error(`${label}: wrong status`);
  await sleep(2500);
}

const DOMAIN = keccak256(toBytes("SeraBolt:OnlyPQ:v1"));
const digest = (to: Hex, signer: Hex, selector: Hex, argsHash: Hex, nonce: bigint) =>
  keccak256(
    encodeAbiParameters(parseAbiParameters("bytes32, uint256, address, address, bytes4, bytes32, uint256, uint256, uint256"), [
      DOMAIN, 9800n, to, signer, selector, argsHash, 0n, nonce, deadline,
    ]),
  );
const mldsa = (secretKey: Uint8Array, m: Hex): Hex => toHex(pqcSign(secretKey, toBytes(m)));
const stranger = generatePqcKeypair();
const ecdsa = (acc: UnifiedAccount, d: Hex) => privateKeyToAccount(acc.privateKey as Hex).sign({ hash: d });
const nonceOf = (to: Hex) =>
  publicClient.readContract({ address: to, abi: checkout.abi, functionName: "pqNonce", args: [owner] }) as Promise<bigint>;

async function receipts() {
  const q = async (msg: object) =>
    (await (await fetch(`${net.rest}/cosmwasm/wasm/v1/contract/${RECEIPTS}/smart/${Buffer.from(JSON.stringify(msg)).toString("base64")}`)).json()).data;
  return { count: await q({ count: {} }), latest: await q({ latest: { limit: 3 } }) };
}

if (!data.txs.checkout_replay || !data.txs.passport_ownerClassicalKeyOnly) {
  await scoped("relayWindow", deployer, 12n, 4_000_000n);
  await scoped("femiWindow", femi, 3n, 900_000n);
}

// ---- retrofit 2 ----
const SEL_CHECKOUT = toFunctionSelector("checkout(string,bool,uint256,uint256,bytes)");
const NOTE = "Sera Bolt retrofit 2";
const orderArgs = (fail: boolean) => keccak256(encodeAbiParameters(parseAbiParameters("string, bool"), [NOTE, fail]));
const order = (fail: boolean, nonce: bigint, sig: Hex) =>
  encodeFunctionData({ abi: checkout.abi, functionName: "checkout", args: [NOTE, fail, nonce, deadline, sig] });
const n = data.txs.checkout_signedOrder ? 0n : await nonceOf(shop);
const d = digest(shop, owner, SEL_CHECKOUT, orderArgs(false), n);

await attempt("checkout_strangersKey", deployer, shop, order(false, n, mldsa(stranger.secretKey, d)), "PQBadSignature");
await attempt("checkout_ownerClassicalKeyOnly", femi, shop, order(false, n, await ecdsa(femi, d)), "PQBadSignature");
if (!data.receiptsBefore) save({ receiptsBefore: (await receipts()).count });
await attempt("checkout_failsAfterBridge", deployer, shop,
  order(true, n, mldsa(femi.pqc.secretKey, digest(shop, owner, SEL_CHECKOUT, orderArgs(true), n))), "EvmSideFailed", 1_200_000n);
if (data.nonceAfterFailure === undefined) {
  save({ nonceAfterFailure: await nonceOf(shop), receiptsAfterFailure: (await receipts()).count });
}
const signed = (data.checkoutCalldata as Hex) ?? order(false, n, mldsa(femi.pqc.secretKey, d));
save({ checkoutCalldata: signed });
await attempt("checkout_signedOrder", deployer, shop, signed, "success", 1_200_000n);
if (!data.nativeReceipt) {
  const after = await receipts();
  const mine = (after.latest.receipts ?? after.latest).find((r: any) => r.note === NOTE);
  save({ receiptsAfterOrder: after.count, nativeReceipt: mine ?? null });
}
await attempt("checkout_replay", deployer, shop, signed, "PQReplay");

// ---- retrofit 3 ----
const SEL_ATTEST = toFunctionSelector("attest(address,uint64,bytes32,uint256,uint256,bytes)");
const SEL_SET = toFunctionSelector("setAssessor(address,uint256,uint256,bytes)");
const evidence = keccak256(toBytes("sera-bolt retrofit 3 evidence"));
const attestArgs = keccak256(encodeAbiParameters(parseAbiParameters("address, uint64, bytes32"), [owner, 90n, evidence]));
const attest = (nonce: bigint, sig: Hex) =>
  encodeFunctionData({ abi: passport.abi, functionName: "attest", args: [owner, 90n, evidence, nonce, deadline, sig] });
const ad = digest(registry, owner, SEL_ATTEST, attestArgs, 0n);

await attempt("passport_strangersKey", deployer, registry, attest(0n, mldsa(stranger.secretKey, ad)), "PQBadSignature");
await attempt("passport_assessorClassicalKeyOnly", femi, registry, attest(0n, await ecdsa(femi, ad)), "PQBadSignature");
const signedAttest = (data.attestCalldata as Hex) ?? attest(0n, mldsa(femi.pqc.secretKey, ad));
save({ attestCalldata: signedAttest });
await attempt("passport_signedAttest", deployer, registry, signedAttest, "success");
await attempt("passport_replay", deployer, registry, signedAttest, "PQReplay");
// The registry's owner is the deployer: its classical key alone cannot replace the assessor.
const setData = digest(registry, relay, SEL_SET, keccak256(encodeAbiParameters(parseAbiParameters("address"), [relay])), 0n);
await attempt("passport_ownerClassicalKeyOnly", deployer, registry,
  encodeFunctionData({ abi: passport.abi, functionName: "setAssessor", args: [relay, 0n, deadline, await ecdsa(deployer, setData)] }),
  "PQBadSignature");

save({
  isReady: await publicClient.readContract({ address: registry, abi: passport.abi, functionName: "isReady", args: [owner] }),
  assessor: await publicClient.readContract({ address: registry, abi: passport.abi, functionName: "assessor" }),
});
if ((await windowStatus(femi)).live) await broadcast(femi, "hybrid", [closeEvmWindowMsg(femi.cosmos)]);
delete data.checkoutCalldata;
delete data.attestCalldata;
save({});
console.log("receipts on the Native side:", data.receiptsBefore, "-> after failure", data.receiptsAfterFailure, "-> after order", data.receiptsAfterOrder);
console.log("nonce after failure:", data.nonceAfterFailure, " native receipt:", JSON.stringify(data.nativeReceipt));
console.log("passport isReady:", data.isReady, " assessor:", data.assessor);
