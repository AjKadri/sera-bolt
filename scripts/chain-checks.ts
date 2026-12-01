/**
 * Two chain behaviours Sera Bolt depends on, checked with mined transactions:
 *  1. `ecrecover` for an account with a PQC key (QoreChain v3.2.8+ window rule);
 *  2. whether a retired ML-DSA key can be rotated back to.
 * Public results go to evidence/chain-checks.json.
 */
import {
  closeEvmWindowMsg,
  generatePqcKeypair,
  generatePqcRecoveryCode,
  pqcSign,
  rotatePqcKeyMsg,
  rotationSignBytes,
  unifiedAccountFromSeed,
  type PqcKeypair,
  type UnifiedAccount,
} from "@qorechain/sdk";
import { keccak256, parseEventLogs, parseSignature, toBytes, type Hex } from "viem";
import { generatePrivateKey, privateKeyToAccount } from "viem/accounts";
import {
  account, artifact, broadcast, evidenceFile, net, openWindow, publicClient, register, sleep, walletFor, windowStatus,
} from "./lib.js";

const { data, save } = evidenceFile("evidence/chain-checks.json");
const deployer = await account("DEPLOYER");
const femi = await account("FEMI");
const wallet = walletFor(deployer);

const hasWindow = await windowStatus(deployer);
if (!hasWindow.live || hasWindow.remainingTxs < 8n) {
  save({ deployerWindowTx: await openWindow(deployer, { blocks: 900n, maxTxs: 24n, maxValueUqor: 12_000_000n }) });
}

// ---- 1. ecrecover ----
const { abi, bytecode } = artifact("EcrecoverProbe");
let probe = data.probe as Hex | undefined;
if (!probe) {
  const hash = await wallet.deployContract({ abi, bytecode, gas: 600_000n });
  probe = (await publicClient.waitForTransactionReceipt({ hash })).contractAddress!;
  save({ probe, probeDeployTx: hash });
  await sleep(3000);
}
const address = probe;
const digest = keccak256(toBytes("sera-bolt ecrecover check"));

async function check(label: string, privateKey: Hex) {
  const signer = privateKeyToAccount(privateKey);
  const { r, s, v } = parseSignature(await signer.sign({ hash: digest }));
  const args = [digest, Number(v), r, s] as const;
  const simulated = (await publicClient.simulateContract({ address, abi, functionName: "probe", args })).result as string;
  const hash = await wallet.writeContract({ address, abi, functionName: "probe", args, gas: 120_000n });
  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  const [log] = parseEventLogs({ abi, logs: receipt.logs, eventName: "Recovered" }) as any[];
  const mined = log.args.signer as string;
  const result = { tx: hash, signer: signer.address, ethCall: simulated, mined, recovered: mined === signer.address };
  save({ [label]: result });
  console.log(`${label.padEnd(34)} eth_call=${simulated === signer.address ? "signer" : simulated}  mined=${result.recovered ? "signer" : mined}  tx ${hash}`);
  await sleep(2500);
}

const closeFemiWindow = async () => {
  if ((await windowStatus(femi)).live) {
    await broadcast(femi, "hybrid", [closeEvmWindowMsg(femi.cosmos)]);
    await sleep(4000);
  }
};

await closeFemiWindow();
await check("noPqcRecord", generatePrivateKey());
await check("femiNoWindow", femi.privateKey as Hex);
save({ femiWindowOtherTargetTx: await openWindow(femi, { blocks: 120n, maxTxs: 1n, maxValueUqor: 1n, allowedTargets: [deployer.evm] }) });
await sleep(3000);
await check("femiWindowNotListingVerifier", femi.privateKey as Hex);
save({ femiWindowProbeTx: await openWindow(femi, { blocks: 120n, maxTxs: 1n, maxValueUqor: 1n, allowedTargets: [address] }) });
await sleep(3000);
await check("femiWindowListingVerifier", femi.privateKey as Hex);
await closeFemiWindow();

// ---- 2. rotate A -> B -> back to A ----
if (!data.rotation) {
  const seed = Uint8Array.from(Buffer.from(generatePrivateKey().slice(2), "hex"));
  const a = await unifiedAccountFromSeed(seed, { recoveryCode: generatePqcRecoveryCode() });
  const fundTx = await wallet.sendTransaction({ to: a.evm as Hex, value: 600_000_000_000_000_000n, gas: 60_000n });
  await publicClient.waitForTransactionReceipt({ hash: fundTx });
  await sleep(4000);
  const registerTx = await register(a);
  await sleep(4000);
  const keyB = generatePqcKeypair();
  const rotate = (as: UnifiedAccount, from: PqcKeypair, to: PqcKeypair) => {
    const bytes = new TextEncoder().encode(rotationSignBytes(net.chainId, 1, as.cosmos, from.publicKey, to.publicKey));
    return broadcast(as, "hybrid", [
      rotatePqcKeyMsg({
        sender: as.cosmos,
        oldPublicKey: from.publicKey,
        newPublicKey: to.publicKey,
        oldSignature: pqcSign(from.secretKey, bytes),
        newSignature: pqcSign(to.secretKey, bytes),
      } as Parameters<typeof rotatePqcKeyMsg>[0]),
    ]);
  };
  const rotateTx = await rotate(a, a.pqc, keyB);
  await sleep(4000);
  let rotateBack: string;
  try {
    rotateBack = `ACCEPTED ${await rotate({ ...a, pqc: keyB }, keyB, a.pqc)}`;
  } catch (e) {
    rotateBack = `refused: ${(e as Error).message.slice(0, 300)}`;
  }
  save({ rotation: { account: a.cosmos, fundTx, registerTx, rotateToBTx: rotateTx, rotateBackToA: rotateBack } });
}
console.log("rotation:", data.rotation);
