/**
 * A0 spike: pqcKeyStatus + pqcVerify called from a contract on qorechain-diana.
 * A registered key must pass, an unregistered one must fail, both as mined txs.
 * Results (public data only) go to evidence/a0.json. Safe to re-run.
 */
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { generatePqcKeypair, pqcSign } from "@qorechain/sdk";
import {
  BaseError,
  ContractFunctionRevertedError,
  decodeAbiParameters,
  formatEther,
  keccak256,
  parseAbiParameters,
  toHex,
  type Abi,
  type Hex,
} from "viem";
import { generatePrivateKey, privateKeyToAccount } from "viem/accounts";
import { account, openWindow, publicClient, register, sleep, walletFor, windowStatus } from "./lib.js";

const artifact = JSON.parse(readFileSync("out/PQSpike.sol/PQSpike.json", "utf8")) as {
  abi: Abi;
  bytecode: { object: Hex };
};
const abi = artifact.abi;

const FILE = "evidence/a0.json";
const evidence: Record<string, any> = existsSync(FILE) ? JSON.parse(readFileSync(FILE, "utf8")) : {};
function save(patch: Record<string, unknown>) {
  Object.assign(evidence, patch);
  mkdirSync("evidence", { recursive: true });
  writeFileSync(FILE, JSON.stringify(evidence, (_, v) => (typeof v === "bigint" ? v.toString() : v), 2) + "\n");
}

function why(e: unknown): string {
  if (e instanceof BaseError) {
    const r = e.walk((x) => x instanceof ContractFunctionRevertedError);
    if (r instanceof ContractFunctionRevertedError && r.data?.errorName) {
      return `${r.data.errorName}(${(r.data.args ?? []).join(", ")})`;
    }
    return e.shortMessage;
  }
  return String(e);
}

const deployer = await account("DEPLOYER");
const femi = await account("FEMI");
const femiAddr = femi.evm as Hex;
const deployerAddr = deployer.evm as Hex;

for (const [name, addr] of [["DEPLOYER", deployerAddr], ["FEMI", femiAddr]] as const) {
  const bal = await publicClient.getBalance({ address: addr });
  console.log(`${name} balance: ${formatEther(bal)} QOR`);
  if (bal === 0n) throw new Error(`${name} is unfunded: send test QOR first (npm run accounts prints the address)`);
}

// 1. Register ML-DSA-87 keys (deployer needs one to open a window; Femi's is the one checked).
for (const [name, acc] of [["deployer", deployer], ["femi", femi]] as const) {
  const hash = await register(acc);
  if (hash) save({ [`${name}RegisterTx`]: hash });
  console.log(`${name} PQC key: ${hash ? `registered, tx ${hash}` : "already registered"}`);
}
await sleep(5000);

// 2. Window for the deployer. Unscoped, because contract creation needs that.
const w = await windowStatus(deployer);
if (!w.live || w.remainingTxs < 3n) {
  const hash = await openWindow(deployer, { blocks: 600n, maxTxs: 6n, maxValueUqor: 3_000_000n });
  save({ windowTx: hash });
  console.log(`window opened: ${hash}`);
} else console.log(`window already live: ${w.remainingTxs} txs left`);

const wallet = walletFor(deployer);

// 3. Deploy.
let contract = evidence.contract as Hex | undefined;
if (!contract) {
  const hash = await wallet.deployContract({ abi, bytecode: artifact.bytecode.object, gas: 1_500_000n });
  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  if (receipt.status !== "success" || !receipt.contractAddress) throw new Error(`deploy failed: ${hash}`);
  contract = receipt.contractAddress;
  save({ contract, deployTx: hash, deployBlock: receipt.blockNumber, deployer: deployerAddr });
  await sleep(3000);
}
console.log(`PQSpike at ${contract}  (deploy tx ${evidence.deployTx})`);
const address = contract;

// 4. What the contract really gets back from pqcKeyStatus.
const unregistered = (evidence.unregistered as Hex) ?? privateKeyToAccount(generatePrivateKey()).address;
save({ femi: femiAddr, unregistered });
for (const [label, signer] of [["femi", femiAddr], ["unregistered", unregistered]] as const) {
  const [ok, ret] = (await publicClient.readContract({ address, abi, functionName: "keyStatusRaw", args: [signer] })) as [boolean, Hex];
  const [registered, algorithmId, pubkey, possessionProven] = decodeAbiParameters(
    parseAbiParameters("bool, uint8, bytes, bool"),
    ret,
  );
  const read = {
    ok,
    returnBytes: (ret.length - 2) / 2,
    registered,
    algorithmId,
    pubkeyBytes: (pubkey.length - 2) / 2,
    pubkeyHash: keccak256(pubkey),
    possessionProven,
  };
  if (label === "femi" && pubkey !== toHex(femi.pqc.publicKey)) throw new Error("registry key is not Femi's key");
  save({ [`keyStatus_${label}`]: read });
  console.log(`keyStatus(${label}):`, read);
}

const sign = async (secretKey: Uint8Array, signer: Hex): Promise<Hex> => {
  const message = (await publicClient.readContract({ address, abi, functionName: "message", args: [signer] })) as Hex;
  return toHex(pqcSign(secretKey, Uint8Array.from(Buffer.from(message.slice(2), "hex"))));
};

async function simulate(signer: Hex, signature: Hex): Promise<string> {
  try {
    await publicClient.simulateContract({ account: deployerAddr, address, abi, functionName: "check", args: [signer, signature], gas: 800_000n });
    return "PASS";
  } catch (e) {
    return why(e);
  }
}

// 5. Send both cases as real transactions (explicit gas, so the failing one is mined as reverted).
async function send(label: string, signer: Hex, signature: Hex, expect: "success" | "reverted") {
  const simulated = await simulate(signer, signature);
  const hash = await wallet.writeContract({ address, abi, functionName: "check", args: [signer, signature], gas: 800_000n });
  const r = await publicClient.waitForTransactionReceipt({ hash });
  save({ [label]: { tx: hash, status: r.status, block: r.blockNumber, gasUsed: r.gasUsed, simulated, logs: r.logs.length } });
  console.log(`${label}: ${r.status}  tx ${hash}  gas ${r.gasUsed}  (eth_call: ${simulated})`);
  if (r.status !== expect) throw new Error(`${label}: expected ${expect}, got ${r.status}`);
  await sleep(3000);
}

const femiSig = await sign(femi.pqc.secretKey, femiAddr);

// Free control: a valid signature from someone else's key, checked against Femi.
const other = generatePqcKeypair();
const control = await simulate(femiAddr, await sign(other.secretKey, femiAddr));
save({ control_wrongKeyAgainstFemi: control });
console.log(`control (other key against Femi, eth_call): ${control}`);
if (!control.startsWith("PQBadSignature")) throw new Error("control did not fail as expected");

await send("registeredPass", femiAddr, femiSig, "success");
await send("unregisteredFail", unregistered, await sign(other.secretKey, unregistered), "reverted");

console.log(`\nA0 spike OK. Evidence in ${FILE}`);
