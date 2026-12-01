/**
 * A2 on testnet: the "before" vaults are drained and the guarded vaults refuse
 * the same attacks, every case as a mined transaction.
 *
 *  - Deployment under an unscoped window; every call afterwards through a window
 *    limited to the vaults (`allowed_targets`).
 *  - Primary row: CallerKeyVault vs CallerKeyVaultGuarded (attacker's own key).
 *  - Attack matrix against QDayVaultPQ (the retrofitted QDayVault).
 *  - Secondary row: QDayVaultECDSA, which REQUIRES A WINDOW FEMI OPENED BY HAND.
 *
 * Re-runnable: finished steps are recorded in evidence/a2.json and skipped.
 */
import {
  buildRegisterPqcKeyMsg,
  closeEvmWindowMsg,
  generatePqcRecoveryCode,
  pqcSign,
  unifiedAccountFromSeed,
  type UnifiedAccount,
} from "@qorechain/sdk";
import {
  BaseError, ContractFunctionRevertedError, encodeAbiParameters, encodeFunctionData, formatEther, keccak256,
  parseAbiParameters, parseEther, parseSignature, serializeSignature, toBytes, toFunctionSelector, toHex,
  type Abi, type Hex,
} from "viem";
import { generatePrivateKey, privateKeyToAccount } from "viem/accounts";
import {
  account, artifact, broadcast, evidenceFile, net, openWindow, publicClient, register, sleep, walletFor, windowStatus,
} from "./lib.js";

const { data, save } = evidenceFile("evidence/a2.json");
data.txs ??= {};
data.contracts ??= {};

const deployer = await account("DEPLOYER");
const femi = await account("FEMI");
const attacker = await account("ATTACKER");
const addr = (a: UnifiedAccount) => a.evm as Hex;
const FAR = () => BigInt(Math.floor(Date.now() / 1000) + 24 * 3600);

save({
  accounts: Object.fromEntries(
    Object.entries({ deployerRelay: deployer, femi, attacker }).map(([k, a]) => [k, { qor1: a.cosmos, evm: a.evm }]),
  ),
});

async function send(from: UnifiedAccount, to: Hex, calldata: Hex, gas: bigint) {
  const hash = await walletFor(from).sendTransaction({ to, data: calldata, gas });
  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  await sleep(2500);
  return { hash, receipt };
}

// ---- funding and keys ----
if (!data.fundAttackerTx) {
  if (!(await windowStatus(deployer)).live) {
    await openWindow(deployer, { blocks: 900n, maxTxs: 20n, maxValueUqor: 12_000_000n });
  }
  const hash = await walletFor(deployer).sendTransaction({ to: addr(attacker), value: parseEther("4"), gas: 100_000n });
  await publicClient.waitForTransactionReceipt({ hash });
  save({ fundAttackerTx: hash });
  await sleep(5000);
}
const attackerRegisterTx = await register(attacker);
if (attackerRegisterTx) { save({ attackerRegisterTx }); await sleep(5000); }

// An account whose key is registered WITHOUT a proof of possession.
if (!data.noProof) {
  const seed = Uint8Array.from(Buffer.from(generatePrivateKey().slice(2), "hex"));
  const acc = await unifiedAccountFromSeed(seed, { recoveryCode: generatePqcRecoveryCode() });
  const w = await windowStatus(deployer);
  if (!w.live) await openWindow(deployer, { blocks: 900n, maxTxs: 20n, maxValueUqor: 12_000_000n });
  const fundTx = await walletFor(deployer).sendTransaction({ to: addr(acc), value: parseEther("0.3"), gas: 100_000n });
  await publicClient.waitForTransactionReceipt({ hash: fundTx });
  await sleep(5000);
  const registerTx = await broadcast(acc, "classical", [buildRegisterPqcKeyMsg(acc.cosmos, { pqcKeypair: acc.pqc })]);
  await sleep(5000);
  // Kept only for this run: sign its one test call before the key is forgotten.
  save({ noProof: { qor1: acc.cosmos, evm: acc.evm, fundTx, registerTx, secretKey: undefined } });
  (globalThis as any).noProofAccount = acc;
}

// ---- deployment (unscoped window: contract creation needs it) ----
const unregistered = (data.unregisteredGuardian as Hex) ?? privateKeyToAccount(generatePrivateKey()).address;
save({ unregisteredGuardian: unregistered });

const PLAN: [string, string, Hex, string][] = [
  ["callerKeyVault", "CallerKeyVault", addr(femi), "1"],
  ["callerKeyVaultGuarded", "CallerKeyVaultGuarded", addr(femi), "1"],
  ["vaultPQ", "QDayVaultPQ", addr(femi), "1"],
  ["vaultECDSA", "QDayVaultECDSA", addr(femi), "1"],
  ["vaultUnregistered", "QDayVaultPQ", unregistered, "0.1"],
  ["vaultNoProof", "QDayVaultPQ", data.noProof.evm as Hex, "0.1"],
];
const missing = PLAN.filter(([key]) => !data.contracts[key]);
if (missing.length) {
  const w = await windowStatus(deployer);
  if (!w.live || w.remainingTxs < BigInt(missing.length) || w.maxValue - w.usedValue < 7_000_000n) {
    save({ deployWindowTx: await openWindow(deployer, { blocks: 900n, maxTxs: 12n, maxValueUqor: 8_000_000n }) });
  }
  for (const [key, name, guardian, value] of missing) {
    const { abi, bytecode } = artifact(name);
    const hash = await walletFor(deployer).deployContract({
      abi, bytecode, args: [guardian], value: parseEther(value), gas: 1_500_000n,
    });
    const r = await publicClient.waitForTransactionReceipt({ hash });
    if (r.status !== "success") throw new Error(`${key} deploy failed ${hash}`);
    data.contracts[key] = { name, address: r.contractAddress, guardian, deployTx: hash };
    save({});
    console.log(`deployed ${key.padEnd(22)} ${r.contractAddress}  ${hash}`);
    await sleep(2500);
  }
}
const at = (key: string) => data.contracts[key].address as Hex;
const targets = PLAN.map(([key]) => at(key));

// ---- scoped windows for every call from here ----
async function scoped(who: "deployer" | "attacker", acc: UnifiedAccount, need: bigint) {
  const w = await windowStatus(acc);
  const isScoped = w.live && (w as any).allowedTargets?.length === targets.length;
  if (isScoped && w.remainingTxs >= need) return;
  const tx = await openWindow(acc, { blocks: 900n, maxTxs: 20n, maxValueUqor: 2_500_000n, allowedTargets: targets });
  const view = await (await fetch(`${net.rest}/qorechain/pqc/v1/evm_window/${acc.cosmos}`)).json();
  save({ [`${who}ScopedWindow`]: { tx, qor1: acc.cosmos, onChain: view } });
  console.log(`${who} scoped window ${tx}`);
  await sleep(3000);
}
await scoped("attacker", attacker, 14n);
await scoped("deployer", deployer, 2n);

// ---- helpers ----
const pqAbi = artifact("QDayVaultPQ").abi;
const guardedAbi = artifact("CallerKeyVaultGuarded").abi;
const callerAbi = artifact("CallerKeyVault").abi;
const ecdsaAbi = artifact("QDayVaultECDSA").abi;
const allErrors = [...pqAbi, ...callerAbi, ...ecdsaAbi].filter((x: any) => x.type === "error") as Abi;

const DOMAIN = keccak256(toBytes("SeraBolt:OnlyPQ:v1"));
const SEL_PQ = toFunctionSelector("withdraw(address,uint256,uint256,uint256,bytes)");
const SEL_CALLER = toFunctionSelector("withdraw(address,uint256,uint256,uint256,bytes,bytes)");
const argsHash = (to: Hex, amount: bigint) => keccak256(encodeAbiParameters(parseAbiParameters("address, uint256"), [to, amount]));
function pqDigest(vault: Hex, guardian: Hex, selector: Hex, to: Hex, amount: bigint, nonce: bigint, deadline: bigint, chainId = 9800n): Hex {
  return keccak256(
    encodeAbiParameters(parseAbiParameters("bytes32, uint256, address, address, bytes4, bytes32, uint256, uint256, uint256"), [
      DOMAIN, chainId, vault, guardian, selector, argsHash(to, amount), 0n, nonce, deadline,
    ]),
  );
}
const mldsa = (acc: UnifiedAccount, message: Hex): Hex => toHex(pqcSign(acc.pqc.secretKey, toBytes(message)));
const nonceOf = (vault: Hex) =>
  publicClient.readContract({ address: vault, abi: pqAbi, functionName: "pqNonce", args: [addr(femi)] }) as Promise<bigint>;

// The local digest must equal the contract's.
{
  const d = FAR();
  const onChain = await publicClient.readContract({
    address: at("vaultPQ"), abi: pqAbi, functionName: "pqDigest", args: [addr(femi), SEL_PQ, argsHash(addr(attacker), 1n), 0n, 0n, d],
  });
  if (onChain !== pqDigest(at("vaultPQ"), addr(femi), SEL_PQ, addr(attacker), 1n, 0n, d)) throw new Error("digest mismatch");
}

function errorName(e: unknown): string {
  if (e instanceof BaseError) {
    const r = e.walk((x) => x instanceof ContractFunctionRevertedError);
    if (r instanceof ContractFunctionRevertedError && r.data?.errorName) return r.data.errorName;
    return e.shortMessage;
  }
  return String(e);
}

/** Send one case as a mined transaction. `expect` is "success" or the error name. */
async function attempt(
  label: string,
  from: UnifiedAccount,
  vault: string,
  calldata: Hex,
  expect: string,
) {
  if (data.txs[label]) return;
  let predicted = "success";
  try {
    await publicClient.call({ account: addr(from), to: at(vault), data: calldata });
  } catch (e) {
    const raw = (e as any).walk?.((x: any) => x.data)?.data;
    const hex = typeof raw === "string" ? raw : raw?.data;
    const hit = (allErrors as any[]).find((x) => hex?.startsWith(toFunctionSelector(`${x.name}(${x.inputs.map((i: any) => i.type).join(",")})`)));
    predicted = hit?.name ?? errorName(e);
  }
  const wanted = expect === "success" ? "success" : "reverted";
  if (predicted !== expect) throw new Error(`${label}: eth_call says ${predicted}, expected ${expect} (nothing sent)`);
  const before = await publicClient.getBalance({ address: at(vault) });
  const { hash, receipt } = await send(from, at(vault), calldata, 400_000n);
  const after = await publicClient.getBalance({ address: at(vault) });
  data.txs[label] = {
    tx: hash, status: receipt.status, result: predicted, vault, from: from.cosmos,
    vaultBalanceBefore: formatEther(before), vaultBalanceAfter: formatEther(after), block: receipt.blockNumber,
  };
  save({});
  console.log(`${label.padEnd(36)} ${receipt.status.padEnd(8)} ${predicted.padEnd(20)} ${formatEther(before)} -> ${formatEther(after)} QOR  ${hash}`);
  if (receipt.status !== wanted) throw new Error(`${label}: expected ${wanted}`);
}

const call5 = (abi: Abi, to: Hex, amount: bigint, nonce: bigint, deadline: bigint, sig: Hex) =>
  encodeFunctionData({ abi, functionName: "withdraw", args: [to, amount, nonce, deadline, sig] });
const call6 = (to: Hex, amount: bigint, nonce: bigint, deadline: bigint, pub: Hex, sig: Hex) =>
  encodeFunctionData({ abi: callerAbi, functionName: "withdraw", args: [to, amount, nonce, deadline, pub, sig] });

const loot = addr(attacker);
const ONE = parseEther("1");
const deadline = FAR();
const attackerPub = toHex(attacker.pqc.publicKey);

// ---- primary row: post-quantum signatures, used unsafely ----
if (!data.txs.primary_before_drained) {
  const message = (await publicClient.readContract({
    address: at("callerKeyVault"), abi: callerAbi, functionName: "withdrawalMessage", args: [loot, ONE, 0n, deadline],
  })) as Hex;
  const identical = call6(loot, ONE, 0n, deadline, attackerPub, mldsa(attacker, message));
  save({ identicalCalldataHash: keccak256(identical) });
  await attempt("primary_before_drained", attacker, "callerKeyVault", identical, "success");
  await attempt("primary_after_identicalCall", attacker, "callerKeyVaultGuarded", identical, "PQBadSignature");
}
await attempt(
  "primary_after_signedForGuarded", attacker, "callerKeyVaultGuarded",
  call6(loot, ONE, 0n, deadline, attackerPub,
    mldsa(attacker, pqDigest(at("callerKeyVaultGuarded"), addr(femi), SEL_CALLER, loot, ONE, 0n, deadline))),
  "PQBadSignature",
);

// ---- secondary row: REQUIRES A WINDOW FEMI OPENED BY HAND ----
if (!data.txs.secondary_after_identicalCall) {
  // QoreX's manual-window defaults: 300 blocks, 5 transactions, 1 QOR, any contract.
  const windowTx = await openWindow(femi, { blocks: 300n, maxTxs: 5n, maxValueUqor: 1_000_000n });
  const view = await (await fetch(`${net.rest}/qorechain/pqc/v1/evm_window/${femi.cosmos}`)).json();
  save({ femiHandOpenedWindow: { tx: windowTx, shape: "300 blocks, 5 txs, 1 QOR, any contract", onChain: view } });
  await sleep(3000);

  // The stolen secp256k1 key signs; the attacker submits from their own account.
  const stolen = privateKeyToAccount(femi.privateKey as Hex);
  const digest = (await publicClient.readContract({
    address: at("vaultECDSA"), abi: ecdsaAbi, functionName: "withdrawDigest", args: [loot, ONE, 0n, deadline],
  })) as Hex;
  const { r, s, v } = parseSignature(await stolen.sign({ hash: digest }));
  const ecdsaSig = serializeSignature({ r, s, v: v! });
  const identical = call5(ecdsaAbi, loot, ONE, 0n, deadline, ecdsaSig);
  await attempt("secondary_before_drained", attacker, "vaultECDSA", identical, "success");
  await attempt("secondary_after_identicalCall", attacker, "vaultPQ", identical, "PQBadSignature");
  await broadcast(femi, "hybrid", [closeEvmWindowMsg(femi.cosmos)]);
  await sleep(4000);
}

// ---- attack matrix against the retrofitted QDayVault ----
const HALF = parseEther("0.5");
const sigFor = (signer: UnifiedAccount, vaultKey: string, guardian: Hex, amount: bigint, nonce: bigint, dl: bigint, chainId = 9800n) =>
  mldsa(signer, pqDigest(at(vaultKey), guardian, SEL_PQ, loot, amount, nonce, dl, chainId));
const nonce = await nonceOf(at("vaultPQ"));

if (!data.txs.matrix_legit) {
  const stolen = privateKeyToAccount(femi.privateKey as Hex);
  const ecdsa = await stolen.sign({ hash: pqDigest(at("vaultPQ"), addr(femi), SEL_PQ, loot, HALF, nonce, deadline) });
  await attempt("matrix_ecdsaOnly", attacker, "vaultPQ", call5(pqAbi, loot, HALF, nonce, deadline, ecdsa), "PQBadSignature");
  await attempt("matrix_attackersOwnKey", attacker, "vaultPQ",
    call5(pqAbi, loot, HALF, nonce, deadline, sigFor(attacker, "vaultPQ", addr(femi), HALF, nonce, deadline)), "PQBadSignature");
  await attempt("matrix_unregisteredKey", attacker, "vaultUnregistered",
    call5(pqAbi, loot, parseEther("0.1"), 0n, deadline,
      sigFor(attacker, "vaultUnregistered", unregistered, parseEther("0.1"), 0n, deadline)), "PQKeyNotRegistered");
  const noProof = (globalThis as any).noProofAccount as UnifiedAccount | undefined;
  if (!data.txs.matrix_noProofOfPossession) {
    if (!noProof) throw new Error("the no-proof key is gone: delete `noProof` and `vaultNoProof` from evidence/a2.json");
    await attempt("matrix_noProofOfPossession", attacker, "vaultNoProof",
      call5(pqAbi, loot, parseEther("0.1"), 0n, deadline,
        sigFor(noProof, "vaultNoProof", data.noProof.evm as Hex, parseEther("0.1"), 0n, deadline)), "PQNoPossessionProof");
  }
  const past = BigInt(Math.floor(Date.now() / 1000) - 3600);
  await attempt("matrix_expired", attacker, "vaultPQ",
    call5(pqAbi, loot, HALF, nonce, past, sigFor(femi, "vaultPQ", addr(femi), HALF, nonce, past)), "PQExpired");
  // Femi's genuine signatures, made for somewhere else.
  await attempt("matrix_otherContract", attacker, "vaultPQ",
    call5(pqAbi, loot, HALF, nonce, deadline, sigFor(femi, "callerKeyVaultGuarded", addr(femi), HALF, nonce, deadline)), "PQBadSignature");
  await attempt("matrix_otherChain", attacker, "vaultPQ",
    call5(pqAbi, loot, HALF, nonce, deadline, sigFor(femi, "vaultPQ", addr(femi), HALF, nonce, deadline, 9801n)), "PQBadSignature");
}

// The legitimate path: Femi signs (no window needed), the relay submits.
const legitFile = data.legitCalldata as Hex | undefined;
const legit = legitFile ?? call5(pqAbi, loot, HALF, nonce, deadline, sigFor(femi, "vaultPQ", addr(femi), HALF, nonce, deadline));
save({ legitCalldata: legit });
await attempt("matrix_legit", deployer, "vaultPQ", legit, "success");
// Replay of the exact calldata that just succeeded.
await attempt("matrix_replay", attacker, "vaultPQ", legit, "PQReplay");

delete data.legitCalldata;
save({});
console.log("\nA2 OK. Evidence in evidence/a2.json");
