/**
 * Shared helpers: testnet accounts, PQC key registration and EVM windows.
 *
 * `register`, `openWindow` and `broadcast` are adapted from `scripts/window.ts`
 * in qorechain/build-before-qday (Apache-2.0), workshop-2/01-qday-vault.
 */
import { StargateClient } from "@cosmjs/stargate";
import {
  EthNativeSigner,
  buildRegisterPqcKeyMsg,
  fetchPqcStatus,
  getNetwork,
  isRegisteredPqcKey,
  openEvmWindowMsg,
  signProofOfPossession,
  unifiedAccountFromSeed,
  type UnifiedAccount,
} from "@qorechain/sdk";
import { evmWindowStatus } from "@qorechain/evm";
import { createPublicClient, createWalletClient, defineChain, http, type Abi, type Hex } from "viem";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { privateKeyToAccount } from "viem/accounts";

const preset = getNetwork("testnet");
export const net = {
  chainId: preset.chainId,
  rest: process.env.QORE_REST_URL?.trim() || preset.endpoints.rest!,
  rpc: process.env.QORE_RPC_URL?.trim() || preset.endpoints.rpc!,
  evmRpc: process.env.QORE_EVM_RPC_URL?.trim() || "https://evm-testnet.qore.host",
};

export const diana = defineChain({
  id: 9800,
  name: "QoreChain Testnet",
  nativeCurrency: { name: "QOR", symbol: "QOR", decimals: 18 },
  rpcUrls: { default: { http: [net.evmRpc] } },
});

export const publicClient = createPublicClient({ chain: diana, transport: http() });

export const ROLES = ["DEPLOYER", "FEMI", "ATTACKER"] as const;
export type Role = (typeof ROLES)[number];

export async function account(role: Role): Promise<UnifiedAccount> {
  const key = process.env[`${role}_PRIVATE_KEY`]?.trim();
  const recoveryCode = process.env[`${role}_PQC_RECOVERY_CODE`]?.trim();
  if (!key || !recoveryCode) throw new Error(`Missing ${role} keys in .env: run \`npm run accounts\``);
  return unifiedAccountFromSeed(Uint8Array.from(Buffer.from(key.slice(2), "hex")), { recoveryCode });
}

export function walletFor(acc: UnifiedAccount) {
  return createWalletClient({ account: privateKeyToAccount(acc.privateKey as `0x${string}`), chain: diana, transport: http() });
}

export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function accountSequence(address: string) {
  const res = await fetch(`${net.rest}/cosmos/auth/v1beta1/accounts/${address}`);
  if (res.status === 404) throw new Error(`${address} does not exist on chain yet: send it some QOR first`);
  if (!res.ok) throw new Error(`account query failed: HTTP ${res.status}`);
  const body = (await res.json()) as { account?: Record<string, any> };
  const acc = (body.account?.base_account ?? body.account ?? {}) as Record<string, string>;
  return { accountNumber: BigInt(acc.account_number ?? "0"), sequence: BigInt(acc.sequence ?? "0") };
}

type Messages = Parameters<EthNativeSigner["sign"]>[0]["messages"];

/** Broadcast on the native lane; resolves with the tx hash once it is in a block. */
export async function broadcast(acc: UnifiedAccount, mode: "hybrid" | "classical", messages: Messages): Promise<string> {
  const { accountNumber, sequence } = await accountSequence(acc.cosmos);
  const signer = new EthNativeSigner(acc, { signMode: mode, rest: net.rest });
  const transport = await StargateClient.connect(net.rpc);
  try {
    const res = (await signer.signAndBroadcast(transport, {
      chainId: net.chainId,
      accountNumber,
      sequence,
      fee: { amount: [{ denom: "uqor", amount: "100000" }], gas: "800000" },
      messages,
    })) as { transactionHash: string; code?: number; rawLog?: string };
    if (res.code) throw new Error(`native tx ${res.transactionHash} failed (code ${res.code}): ${res.rawLog}`);
    return res.transactionHash;
  } finally {
    transport.disconnect();
  }
}

/** Register the account's ML-DSA-87 key with a proof of possession. Returns the tx hash, or null if already done. */
export async function register(acc: UnifiedAccount): Promise<string | null> {
  const pqc = await fetchPqcStatus({ rest: net.rest, address: acc.cosmos });
  if (pqc.registered) {
    if (isRegisteredPqcKey(pqc, acc.pqc.publicKey) === false) {
      throw new Error(`${acc.cosmos} has a PQC key registered that is not the one in .env`);
    }
    return null;
  }
  // Registration is the one message the chain accepts signed classically.
  const proofOfPossession = signProofOfPossession({ chainId: net.chainId, account: acc.cosmos, keypair: acc.pqc });
  return broadcast(acc, "classical", [buildRegisterPqcKeyMsg(acc.cosmos, { pqcKeypair: acc.pqc, proofOfPossession })]);
}

export const windowStatus = (acc: UnifiedAccount) => evmWindowStatus({ rest: net.rest, address: acc.cosmos });

export async function openWindow(
  acc: UnifiedAccount,
  opts: { blocks: bigint; maxTxs: bigint; maxValueUqor: bigint; allowedTargets?: readonly string[] },
): Promise<string> {
  const msg = openEvmWindowMsg({
    sender: acc.cosmos,
    blocks: opts.blocks,
    maxTxs: opts.maxTxs,
    maxValue: opts.maxValueUqor,
    allowedTargets: opts.allowedTargets,
  });
  const before = await publicClient.getTransactionCount({ address: acc.evm as `0x${string}` });
  const hash = await broadcast(acc, "hybrid", [msg]);
  // Opening a window advances the nonce; wait until the EVM RPC sees it.
  for (let i = 0; i < 30; i++) {
    const nonce = await publicClient.getTransactionCount({ address: acc.evm as `0x${string}` });
    if (nonce > before && (await windowStatus(acc)).live) return hash;
    await sleep(1000);
  }
  throw new Error(`window tx ${hash} sent, but no live window after 30 s`);
}

/** Forge artifact: ABI and creation bytecode. */
export function artifact(name: string): { abi: Abi; bytecode: Hex } {
  const a = JSON.parse(readFileSync(`out/${name}.sol/${name}.json`, "utf8"));
  return { abi: a.abi, bytecode: a.bytecode.object };
}

/** A small JSON record of public results (addresses, tx hashes). */
export function evidenceFile(path: string) {
  const data: Record<string, any> = existsSync(path) ? JSON.parse(readFileSync(path, "utf8")) : {};
  const save = (patch: Record<string, unknown>) => {
    Object.assign(data, patch);
    mkdirSync("evidence", { recursive: true });
    writeFileSync(path, JSON.stringify(data, (_, v) => (typeof v === "bigint" ? v.toString() : v), 2) + "\n");
  };
  return { data, save };
}
