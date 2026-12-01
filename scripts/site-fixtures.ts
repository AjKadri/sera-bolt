/**
 * Prepare the demo page: the calldata of every refused attack, signed ahead of
 * time so the server never holds the owner's keys. Writes site/fixtures.json
 * (public data only).
 *
 * No fixture is a usable authorisation anywhere: each one is refused for the
 * reason it demonstrates, whoever submits it.
 */
import { buildRegisterPqcKeyMsg, generatePqcRecoveryCode, pqcSign, unifiedAccountFromSeed, type UnifiedAccount } from "@qorechain/sdk";
import {
  encodeAbiParameters, encodeFunctionData, keccak256, parseAbiParameters, parseEther, toBytes, toFunctionSelector, toHex,
  type Hex,
} from "viem";
import { generatePrivateKey, privateKeyToAccount } from "viem/accounts";
import {
  account, artifact, broadcast, evidenceFile, openWindow, publicClient, sleep, walletFor, windowStatus,
} from "./lib.js";

const a2 = evidenceFile("evidence/a2.json").data;
const { data, save } = evidenceFile("evidence/site.json");
const deployer = await account("DEPLOYER");
const femi = await account("FEMI");
const attacker = await account("ATTACKER");
const addr = (a: UnifiedAccount) => a.evm as Hex;
const femiAddr = addr(femi);
const loot = addr(attacker);
// Far enough out that the page keeps refusing for the stated reason through judging.
const deadline = BigInt(Math.floor(Date.now() / 1000) + 120 * 24 * 3600);

const pq = artifact("QDayVaultPQ");
const guarded = artifact("CallerKeyVaultGuarded");
const vaultPQ = a2.contracts.vaultPQ.address as Hex;
const guardedAt = a2.contracts.callerKeyVaultGuarded.address as Hex;
const unregisteredAt = a2.contracts.vaultUnregistered.address as Hex;

async function deployerWindow() {
  const w = await windowStatus(deployer);
  if (!w.live || w.remainingTxs < 4n || w.maxValue - w.usedValue < 1_500_000n) {
    await openWindow(deployer, { blocks: 600n, maxTxs: 8n, maxValueUqor: 2_500_000n });
  }
}

async function deploy(name: string, guardian: Hex, value: string) {
  await deployerWindow();
  const { abi, bytecode } = artifact(name);
  const hash = await walletFor(deployer).deployContract({ abi, bytecode, args: [guardian], value: parseEther(value), gas: 1_500_000n });
  const r = await publicClient.waitForTransactionReceipt({ hash });
  if (r.status !== "success") throw new Error(`${name} deploy failed: ${hash}`);
  await sleep(3000);
  return { address: r.contractAddress!, deployTx: hash };
}

// The refillable "before" vault.
if (!data.callerKeyDemo) save({ callerKeyDemo: await deploy("CallerKeyVaultDemo", femiAddr, "0.01") });

// A signer with a key registered without proof of possession, and a vault it guards.
if (!data.noProof) {
  const seed = Uint8Array.from(Buffer.from(generatePrivateKey().slice(2), "hex"));
  const acc = await unifiedAccountFromSeed(seed, { recoveryCode: generatePqcRecoveryCode() });
  await deployerWindow();
  const fundTx = await walletFor(deployer).sendTransaction({ to: addr(acc), value: parseEther("0.3"), gas: 100_000n });
  await publicClient.waitForTransactionReceipt({ hash: fundTx });
  await sleep(5000);
  const registerTx = await broadcast(acc, "classical", [buildRegisterPqcKeyMsg(acc.cosmos, { pqcKeypair: acc.pqc })]);
  await sleep(5000);
  const vault = await deploy("QDayVaultPQ", addr(acc), "0.01");
  (globalThis as any).noProofSigner = acc;
  save({ noProof: { signer: acc.evm, fundTx, registerTx, vault } });
}

const SEL = toFunctionSelector("withdraw(address,uint256,uint256,uint256,bytes)");
const SEL6 = toFunctionSelector("withdraw(address,uint256,uint256,uint256,bytes,bytes)");
const DOMAIN = keccak256(toBytes("SeraBolt:OnlyPQ:v1"));
const AMOUNT = parseEther("0.01");
function digest(vault: Hex, signer: Hex, selector: Hex, amount: bigint, nonce: bigint, dl: bigint, chainId = 9800n): Hex {
  const argsHash = keccak256(encodeAbiParameters(parseAbiParameters("address, uint256"), [loot, amount]));
  return keccak256(
    encodeAbiParameters(parseAbiParameters("bytes32, uint256, address, address, bytes4, bytes32, uint256, uint256, uint256"), [
      DOMAIN, chainId, vault, signer, selector, argsHash, 0n, nonce, dl,
    ]),
  );
}
const mldsa = (acc: UnifiedAccount, m: Hex): Hex => toHex(pqcSign(acc.pqc.secretKey, toBytes(m)));
const call = (amount: bigint, nonce: bigint, dl: bigint, sig: Hex) =>
  encodeFunctionData({ abi: pq.abi, functionName: "withdraw", args: [loot, amount, nonce, dl, sig] });
const nonceOf = async (vault: Hex, signer: Hex) =>
  (await publicClient.readContract({ address: vault, abi: pq.abi, functionName: "pqNonce", args: [signer] })) as bigint;

// One genuine withdrawal, so that its calldata can be replayed from then on.
if (!data.replayOf) {
  const n = await nonceOf(vaultPQ, femiAddr);
  const calldata = call(AMOUNT, n, deadline, mldsa(femi, digest(vaultPQ, femiAddr, SEL, AMOUNT, n, deadline)));
  await deployerWindow();
  const hash = await walletFor(deployer).sendTransaction({ to: vaultPQ, data: calldata, gas: 400_000n });
  const r = await publicClient.waitForTransactionReceipt({ hash });
  if (r.status !== "success") throw new Error(`legitimate withdrawal failed: ${hash}`);
  await sleep(3000);
  save({ replayOf: { tx: hash, calldata } });
}

const nonce = await nonceOf(vaultPQ, femiAddr);
const past = BigInt(Math.floor(Date.now() / 1000) - 3600);
const stolen = privateKeyToAccount(femi.privateKey as Hex);
const noProof = (globalThis as any).noProofSigner as UnifiedAccount | undefined;
const previous: any[] = data.rows ?? [];
const keep = (id: string) => previous.find((r) => r.id === id)?.calldata as Hex | undefined;
const noProofCall =
  keep("noProof") ??
  call(AMOUNT, 0n, deadline, mldsa(noProof!, digest(data.noProof.vault.address, data.noProof.signer, SEL, AMOUNT, 0n, deadline)));

const rec = (k: string) => a2.txs[k].tx as string;
const rows = [
  {
    id: "callerKeyAfter", group: "primary", title: "Attacker's own key, signed for the guarded vault",
    to: guardedAt, expected: "PQBadSignature", recorded: rec("primary_after_signedForGuarded"),
    calldata: encodeFunctionData({
      abi: guarded.abi, functionName: "withdraw",
      args: [loot, AMOUNT, 0n, deadline, toHex(attacker.pqc.publicKey),
        mldsa(attacker, digest(guardedAt, femiAddr, SEL6, AMOUNT, 0n, deadline))],
    }),
  },
  {
    id: "ecdsaOnly", title: "ECDSA signature only (the owner's stolen key)", to: vaultPQ, expected: "PQBadSignature",
    recorded: rec("matrix_ecdsaOnly"),
    calldata: call(AMOUNT, nonce, deadline, await stolen.sign({ hash: digest(vaultPQ, femiAddr, SEL, AMOUNT, nonce, deadline) })),
  },
  {
    id: "ownKey", title: "Attacker's own valid ML-DSA key and signature", to: vaultPQ, expected: "PQBadSignature",
    recorded: rec("matrix_attackersOwnKey"),
    calldata: call(AMOUNT, nonce, deadline, mldsa(attacker, digest(vaultPQ, femiAddr, SEL, AMOUNT, nonce, deadline))),
  },
  {
    id: "unregistered", title: "Signer with no registered key", to: unregisteredAt, expected: "PQKeyNotRegistered",
    recorded: rec("matrix_unregisteredKey"),
    calldata: call(AMOUNT, 0n, deadline,
      mldsa(attacker, digest(unregisteredAt, a2.unregisteredGuardian, SEL, AMOUNT, 0n, deadline))),
  },
  {
    id: "noProof", title: "Key registered without proof of possession", to: data.noProof.vault.address as Hex,
    expected: "PQNoPossessionProof", recorded: rec("matrix_noProofOfPossession"), calldata: noProofCall,
  },
  {
    id: "expired", title: "Expired signature", to: vaultPQ, expected: "PQExpired", recorded: rec("matrix_expired"),
    calldata: call(AMOUNT, nonce, past, mldsa(femi, digest(vaultPQ, femiAddr, SEL, AMOUNT, nonce, past))),
  },
  {
    // Bound to a contract with a different function selector, so it authorises nothing there either.
    id: "otherContract", title: "Owner's signature for another contract", to: vaultPQ, expected: "PQBadSignature",
    recorded: rec("matrix_otherContract"),
    calldata: call(AMOUNT, nonce, deadline, mldsa(femi, digest(guardedAt, femiAddr, SEL, AMOUNT, nonce, deadline))),
  },
  {
    id: "otherChain", title: "Owner's signature for another chain (9801)", to: vaultPQ, expected: "PQBadSignature",
    recorded: rec("matrix_otherChain"),
    calldata: call(AMOUNT, nonce, deadline, mldsa(femi, digest(vaultPQ, femiAddr, SEL, AMOUNT, nonce, deadline, 9801n))),
  },
  {
    id: "replay", title: "Replay of a withdrawal that already succeeded", to: vaultPQ, expected: "PQReplay",
    recorded: rec("matrix_replay"), calldata: data.replayOf.calldata as Hex,
  },
];

// Every fixture must be refused for its stated reason before it is published.
const errors = (pq.abi as any[]).filter((x) => x.type === "error");
for (const row of rows) {
  let got = "success";
  try {
    await publicClient.call({ account: loot, to: row.to, data: row.calldata });
  } catch (e: any) {
    const raw = e.walk?.((x: any) => x.data)?.data;
    const hex: string = typeof raw === "string" ? raw : raw?.data;
    got = errors.find((x) => hex?.startsWith(toFunctionSelector(`${x.name}(${x.inputs.map((i: any) => i.type).join(",")})`)))?.name ?? "unknown";
  }
  console.log(`${row.id.padEnd(16)} ${got}`);
  if (got !== row.expected) throw new Error(`${row.id}: expected ${row.expected}, got ${got}`);
}
save({ rows, deadline });

const fs = await import("node:fs");
fs.writeFileSync(
  "site/fixtures.json",
  JSON.stringify(
    {
      chainId: 9800,
      attacker: loot,
      demoVault: data.callerKeyDemo.address,
      guardedVault: vaultPQ,
      targets: [...new Set([data.callerKeyDemo.address, ...rows.map((r) => r.to)])],
      recorded: {
        before: rec("primary_before_drained"),
        ecdsaBefore: rec("secondary_before_drained"),
        ecdsaAfter: rec("secondary_after_identicalCall"),
        legit: rec("matrix_legit"),
      },
      rows,
    },
    null,
    2,
  ) + "\n",
);
console.log("wrote site/fixtures.json");
