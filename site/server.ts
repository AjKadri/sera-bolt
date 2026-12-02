/**
 * The attack-matrix page and its relay. Testnet only.
 *
 * Holds one key pair: the ATTACKER's. The owner's keys are never here; their
 * attacks are calldata signed in advance (site/fixtures.json).
 *
 *  - "simulate": eth_call against the live contracts. Free.
 *  - "send": a mined transaction from the attacker account. Rate limited.
 *  - kill switch: while the KILL file exists, nothing is sent.
 */
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { pqcSign } from "@qorechain/sdk";
import {
  encodeFunctionData, formatEther, parseAbi, parseEther, toBytes, toFunctionSelector, toHex, type Hex,
} from "viem";
import { account, openWindow, publicClient, walletFor, windowStatus } from "../scripts/lib.js";

const HERE = process.env.SITE_DIR ?? dirname(fileURLToPath(import.meta.url));
const PORT = Number(process.env.PORT ?? 8847);
const KILL = process.env.KILL_FILE ?? join(HERE, "KILL");
const LIMITS = {
  perIpTxPerHour: Number(process.env.PER_IP_TX_PER_HOUR ?? 24),
  txPerDay: Number(process.env.TX_PER_DAY ?? 300),
  simPerIpPerMinute: 90,
};

type Row = { id: string; group?: string; title: string; to: Hex; expected: string; recorded: string; calldata: Hex };
const fx = JSON.parse(readFileSync(join(HERE, "fixtures.json"), "utf8")) as {
  attacker: Hex; demoVault: Hex; guardedVault: Hex; targets: Hex[]; recorded: Record<string, string>; rows: Row[];
};

const retrofits = JSON.parse(readFileSync(join(HERE, "retrofits.json"), "utf8")) as { txs: { hash: string }[] }[];

const ERRORS = [
  "PQBadSignature(address)", "PQKeyNotRegistered(address)", "PQNoPossessionProof(address)", "PQExpired(uint256)",
  "PQReplay(address,uint256,uint256)", "PQPrecompileInactive(address)", "PQPrecompileFailed(address)",
  "PQWrongAlgorithm(address,uint8)", "BadPqcSignature()", "BadNonce()",
].map((s) => [toFunctionSelector(s), s.split("(")[0]!] as const);

const beforeAbi = parseAbi([
  "function nonce() view returns (uint256)",
  "function withdrawalMessage(address to, uint256 amount, uint256 nonce_, uint256 deadline) view returns (bytes)",
  "function withdraw(address to, uint256 amount, uint256 nonce_, uint256 deadline, bytes pqPubkey, bytes pqSig)",
]);

const attacker = await account("ATTACKER");
if (attacker.evm.toLowerCase() !== fx.attacker.toLowerCase()) throw new Error("fixtures were made for another attacker");
const wallet = walletFor(attacker);
const from = attacker.evm as Hex;

async function simulate(to: Hex, data: Hex): Promise<string> {
  try {
    await publicClient.call({ account: from, to, data });
    return "success";
  } catch (e: any) {
    const raw = e.walk?.((x: any) => x.data)?.data;
    const hex: string | undefined = typeof raw === "string" ? raw : raw?.data;
    const hit = hex && ERRORS.find(([sel]) => hex.startsWith(sel));
    if (hit) return hit[1];
    throw e; // an RPC problem, not a contract answer
  }
}

// ---- sending: one at a time, so nonces and the window stay consistent ----
let queue: Promise<unknown> = Promise.resolve();
function serial<T>(job: () => Promise<T>): Promise<T> {
  const next = queue.then(job, job);
  queue = next.catch(() => {});
  return next;
}

/** A window limited to the demo contracts, with room for `txs` more transactions. */
async function ensureWindow(txs: bigint) {
  const w = await windowStatus(attacker);
  const targets = ((w as any).allowedTargets ?? []).map((t: string) => t.toLowerCase());
  const covered = fx.targets.every((t) => targets.includes(t.toLowerCase()));
  if (w.live && covered && w.remainingTxs >= txs && w.remainingBlocks > 40n && w.maxValue - w.usedValue > txs * 110_000n) return;
  await openWindow(attacker, { blocks: 1200n, maxTxs: 60n, maxValueUqor: 3_000_000n, allowedTargets: fx.targets });
}

const nextNonce = () => publicClient.getTransactionCount({ address: from, blockTag: "pending" });

async function mined(hash: Hex) {
  const r = await publicClient.waitForTransactionReceipt({ hash, timeout: 45_000 });
  return { hash, status: r.status, gasUsed: Number(r.gasUsed) };
}

// Calldata alone has a minimum gas cost; a public key plus a signature needs more.
const gasFor = (data: Hex) => (data.length > 12_000 ? 420_000n : 300_000n);

/** Send several attacks with consecutive nonces, then wait for all of them. */
async function sendRows(rows: Row[]) {
  const results = await Promise.all(rows.map(async (r) => ({ id: r.id, result: await simulate(r.to, r.calldata) })));
  const hashes = await serial(async () => {
    await ensureWindow(BigInt(rows.length));
    let nonce = await nextNonce();
    const out: Hex[] = [];
    for (const r of rows) {
      out.push(await wallet.sendTransaction({ to: r.to, data: r.calldata, gas: gasFor(r.calldata), nonce: nonce++ }));
    }
    return out;
  });
  const receipts = await Promise.all(hashes.map(mined));
  return results.map((r, i) => ({ ...r, ...receipts[i]! }));
}

/** "Before": refill the flawed vault, then drain it with the attacker's own key. */
async function drainBefore() {
  return serial(async () => {
    await ensureWindow(2n);
    const vault = fx.demoVault;
    const amount = parseEther("0.001");
    let nonce = await nextNonce();
    if ((await publicClient.getBalance({ address: vault })) < amount) {
      const top = await wallet.sendTransaction({ to: vault, value: amount, gas: 60_000n, nonce: nonce++ });
      await publicClient.waitForTransactionReceipt({ hash: top, timeout: 45_000 });
    }
    const held = await publicClient.getBalance({ address: vault });
    const vaultNonce = await publicClient.readContract({ address: vault, abi: beforeAbi, functionName: "nonce" });
    const deadline = BigInt(Math.floor(Date.now() / 1000) + 600);
    const message = await publicClient.readContract({
      address: vault, abi: beforeAbi, functionName: "withdrawalMessage", args: [from, held, vaultNonce, deadline],
    });
    const data = encodeFunctionData({
      abi: beforeAbi, functionName: "withdraw",
      args: [from, held, vaultNonce, deadline, toHex(attacker.pqc.publicKey), toHex(pqcSign(attacker.pqc.secretKey, toBytes(message)))],
    });
    const hash = await wallet.sendTransaction({ to: vault, data, gas: 400_000n, nonce });
    const r = await mined(hash);
    const after = await publicClient.getBalance({ address: vault });
    return { ...r, balanceBefore: formatEther(held), balanceAfter: formatEther(after) };
  });
}

/** Step 1 of the story: a real deposit into the flawed demo vault. */
async function fundBefore() {
  return serial(async () => {
    await ensureWindow(1n);
    const hash = await wallet.sendTransaction({ to: fx.demoVault, value: parseEther("0.001"), gas: 60_000n, nonce: await nextNonce() });
    const r = await mined(hash);
    return { ...r, balance: formatEther(await publicClient.getBalance({ address: fx.demoVault })) };
  });
}

const guardedVault = () => fx.rows.find((r) => r.group === "primary")!.to;

async function health() {
  const block = await Promise.race([
    publicClient.getBlockNumber(),
    new Promise<never>((_, no) => setTimeout(() => no(new Error("RPC timeout")), 4000).unref()),
  ]);
  return { status: "ok", block: Number(block), live: !existsSync(KILL) };
}

// ---- receipts: what the chain says happened, independent of any explorer ----
const receiptCache = new Map<string, string>();
const recordedHashes = () =>
  [
    ...Object.values(fx.recorded),
    ...fx.rows.map((r) => r.recorded),
    ...retrofits.flatMap((r) => r.txs.map((t) => t.hash)),
  ] as Hex[];

async function recordedReceipts() {
  await Promise.all(
    recordedHashes()
      .filter((h) => !receiptCache.has(h))
      .map(async (hash) => {
        const r = await publicClient.getTransactionReceipt({ hash });
        receiptCache.set(hash, r.status);
      }),
  );
  return Object.fromEntries(receiptCache);
}

// ---- limits ----
const hits = new Map<string, number[]>();
let day = { date: "", used: 0 };
function take(key: string, windowMs: number, max: number, cost: number): boolean {
  const now = Date.now();
  const list = (hits.get(key) ?? []).filter((t) => now - t < windowMs);
  if (list.length + cost > max) return false;
  for (let i = 0; i < cost; i++) list.push(now);
  hits.set(key, list);
  return true;
}
function budget(ip: string, cost: number): string | null {
  if (existsSync(KILL)) return "Live sending is switched off. Simulation still works, and recorded transactions are linked.";
  const today = new Date().toISOString().slice(0, 10);
  if (day.date !== today) day = { date: today, used: 0 };
  if (day.used + cost > LIMITS.txPerDay) return "Today's transaction budget is used up. Simulation still works.";
  if (!take(`tx:${ip}`, 3_600_000, LIMITS.perIpTxPerHour, cost)) return "Hourly limit for your address reached. Simulation still works.";
  day.used += cost;
  return null;
}
setInterval(() => {
  for (const [k, v] of hits) if (!v.some((t) => Date.now() - t < 3_600_000)) hits.delete(k);
}, 600_000).unref();

// ---- http ----
// The only files served besides the API.
// Icons and the link-preview image: static, binary, cached.
const ASSETS: Record<string, [file: string, type: string]> = {
  "/favicon.svg": ["public/icons/favicon.svg", "image/svg+xml"],
  "/favicon.ico": ["public/icons/favicon.ico", "image/x-icon"],
  "/favicon-32.png": ["public/icons/favicon-32.png", "image/png"],
  "/apple-touch-icon.png": ["public/icons/apple-touch-icon.png", "image/png"],
  "/og.png": ["public/icons/og.png", "image/png"],
};

const PAGES: Record<string, [file: string, type: string]> = {
  "/": ["public/index.html", "text/html"],
  "/demo": ["public/demo.html", "text/html"],
  "/demo/": ["public/demo.html", "text/html"],
  "/style.css": ["public/style.css", "text/css"],
};

function reply(res: ServerResponse, status: number, body: unknown, type = "application/json") {
  res.writeHead(status, {
    "content-type": `${type}; charset=utf-8`,
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
    "referrer-policy": "no-referrer",
    "content-security-policy":
      "default-src 'none'; style-src 'self' 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; font-src 'self'; img-src 'self' data:; frame-ancestors 'none'",
  });
  res.end(typeof body === "string" ? body : JSON.stringify(body));
}

const clientIp = (req: IncomingMessage) =>
  // Only the local reverse proxy can reach us; the last entry is the one it added.
  String(req.headers["x-forwarded-for"] ?? req.socket.remoteAddress ?? "?").split(",").pop()!.trim();

async function body(req: IncomingMessage): Promise<any> {
  let text = "";
  for await (const chunk of req) {
    text += chunk;
    if (text.length > 1000) throw new Error("request too large");
  }
  return text ? JSON.parse(text) : {};
}

const row = (id: unknown) => fx.rows.find((r) => r.id === id);

createServer(async (req, res) => {
  const path = (req.url ?? "/").split("?")[0];
  try {
    const page = req.method === "GET" ? PAGES[path!] : undefined;
    if (page) return reply(res, 200, readFileSync(join(HERE, page[0]), "utf8"), page[1]);
    if (req.method === "GET" && ASSETS[path]) {
      res.writeHead(200, { "content-type": ASSETS[path][1], "cache-control": "public, max-age=86400", "x-content-type-options": "nosniff" });
      return res.end(readFileSync(join(HERE, ASSETS[path][0])));
    }
    if (req.method === "GET" && path === "/font.woff2") {
      res.writeHead(200, { "content-type": "font/woff2", "cache-control": "public, max-age=604800", "x-content-type-options": "nosniff" });
      return res.end(readFileSync(join(HERE, "public/display.woff2")));
    }
    if (req.method === "GET" && path === "/api/matrix") {
      return reply(res, 200, {
        ...fx, rows: fx.rows.map(({ calldata, ...r }) => r), live: !existsSync(KILL), limits: LIMITS,
      });
    }
    // Only the fixed set of recorded hashes; each is fetched once and cached.
    if (req.method === "GET" && path === "/health") {
      try { return reply(res, 200, await health()); } catch { return reply(res, 503, { status: "degraded", live: !existsSync(KILL) }); }
    }
    if (req.method === "GET" && path === "/api/vaults") {
      const [before, guarded] = await Promise.all([fx.demoVault, guardedVault()].map((address) => publicClient.getBalance({ address })));
      return reply(res, 200, { before: formatEther(before!), guarded: formatEther(guarded!) });
    }
    if (req.method === "GET" && path === "/api/receipts") return reply(res, 200, await recordedReceipts());
    if (req.method === "GET" && path === "/api/retrofits") return reply(res, 200, retrofits);
    if (req.method !== "POST" || !path!.startsWith("/api/")) return reply(res, 404, { error: "not found" });
    // A cross-site page cannot send JSON without a preflight, which we never approve.
    if (!String(req.headers["content-type"]).startsWith("application/json")) return reply(res, 415, { error: "send JSON" });
    const ip = clientIp(req);
    const input = await body(req);

    if (path === "/api/simulate") {
      const r = row(input.id);
      if (!r) return reply(res, 404, { error: "unknown attack" });
      if (!take(`sim:${ip}`, 60_000, LIMITS.simPerIpPerMinute, 1)) return reply(res, 429, { error: "Slow down." });
      return reply(res, 200, { id: r.id, result: await simulate(r.to, r.calldata) });
    }
    // "send-all" may name a subset; only rows from the fixed list can ever be sent.
    const chosen = Array.isArray(input.ids) ? fx.rows.filter((r) => input.ids.includes(r.id)) : fx.rows;
    const rows = path === "/api/send-all" ? chosen : path === "/api/send" ? [row(input.id)].filter((r): r is Row => !!r) : null;
    if (rows) {
      if (!rows.length) return reply(res, 404, { error: "unknown attack" });
      const refused = budget(ip, rows.length);
      if (refused) return reply(res, 429, { error: refused });
      return reply(res, 200, { results: await sendRows(rows) });
    }
    if (path === "/api/fund-before") {
      const refused = budget(ip, 1);
      if (refused) return reply(res, 429, { error: refused });
      return reply(res, 200, await fundBefore());
    }
    if (path === "/api/drain-before") {
      const refused = budget(ip, 2);
      if (refused) return reply(res, 429, { error: refused });
      return reply(res, 200, await drainBefore());
    }
    return reply(res, 404, { error: "not found" });
  } catch (e) {
    console.error(path, (e as Error).message?.slice(0, 300));
    return reply(res, 502, { error: "The testnet did not answer. The recorded transaction for this case is linked." });
  }
}).listen(PORT, "127.0.0.1", () => console.log(`sera-bolt site on http://127.0.0.1:${PORT}`));
