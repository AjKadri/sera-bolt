/**
 * A window shaped as QoreX documents its per-transaction window (1 tx, about ten
 * minutes, limited to the called contract): when does `ecrecover` still accept
 * the owner's signature, relayed by someone else?
 * Public results go to evidence/qorex-window.json.
 */
import { closeEvmWindowMsg } from "@qorechain/sdk";
import { keccak256, parseEventLogs, parseSignature, toBytes, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import {
  account, artifact, broadcast, evidenceFile, openWindow, publicClient, sleep, walletFor, windowStatus,
} from "./lib.js";

const { save } = evidenceFile("evidence/qorex-window.json");
const deployer = await account("DEPLOYER");
const femi = await account("FEMI");
const relay = walletFor(deployer);
const { abi } = artifact("EcrecoverProbe");
const probe = evidenceFile("evidence/chain-checks.json").data.probe as Hex;

const owner = privateKeyToAccount(femi.privateKey as Hex);
const digest = keccak256(toBytes("sera-bolt window shape check"));
const { r, s, v } = parseSignature(await owner.sign({ hash: digest }));
const args = [digest, Number(v), r, s] as const;

async function recovered(wallet: ReturnType<typeof walletFor>, label: string) {
  const hash = await wallet.writeContract({ address: probe, abi, functionName: "probe", args, gas: 120_000n });
  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  const [log] = parseEventLogs({ abi, logs: receipt.logs, eventName: "Recovered" }) as any[];
  const w = await windowStatus(femi);
  const row = {
    tx: hash,
    block: receipt.blockNumber,
    ownerAccepted: log.args.signer === owner.address,
    window: { live: w.live, usedTxs: w.usedTxs, maxTxs: w.maxTxs, expiryHeight: w.expiryHeight },
  };
  save({ [label]: row });
  console.log(`${label.padEnd(26)} accepted=${row.ownerAccepted}  window live=${w.live} used=${w.usedTxs}/${w.maxTxs}  tx ${hash}`);
  await sleep(3000);
}

if (!(await windowStatus(deployer)).live) {
  await openWindow(deployer, { blocks: 300n, maxTxs: 5n, maxValueUqor: 1_000_000n });
}
if ((await windowStatus(femi)).live) {
  await broadcast(femi, "hybrid", [closeEvmWindowMsg(femi.cosmos)]);
  await sleep(4000);
}

const windowTx = await openWindow(femi, { blocks: 300n, maxTxs: 1n, maxValueUqor: 60_000n, allowedTargets: [probe] });
save({ probe, windowTx, shape: { blocks: 300, maxTxs: 1, maxValueUqor: 60000, allowedTargets: [probe] } });
await sleep(3000);
await recovered(relay, "relayedBeforeOwnersTx");
await recovered(relay, "relayedAgainBeforeOwnersTx");
await recovered(walletFor(femi), "ownersOneTransaction");
await recovered(relay, "relayedAfterOwnersTx");
