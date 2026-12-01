// Writes retrofits.json for the page: each diff and its testnet transactions.
import { readFileSync, writeFileSync } from "node:fs";

const read = (f) => readFileSync(f, "utf8");
const a2 = JSON.parse(read("evidence/a2.json")).txs;
const a5 = JSON.parse(read("evidence/a5.json")).txs;
const txs = (source, rows) => rows.map(([key, label]) => ({ label, hash: source[key].tx }));

const retrofits = [
  {
    title: "1. QDayVault, the official workshop vault",
    note: "The hand-written post-quantum check becomes one modifier.",
    diff: "docs/diffs/retrofit-1-qday-vault.diff",
    txs: txs(a2, [["matrix_legit", "Owner's signed withdrawal"], ["matrix_attackersOwnKey", "Attacker's own key"], ["matrix_replay", "Replay"]]),
  },
  {
    title: "2. Cross-VM checkout, the official workshop example",
    note: "The guard composes with the bridge call: a failure after it undoes both sides and keeps the nonce. Anyone may order from the original, by design.",
    diff: "docs/diffs/retrofit-2-cross-vm-checkout.diff",
    txs: txs(a5, [
      ["checkout_signedOrder", "Owner's signed order (writes the Native receipt)"],
      ["checkout_strangersKey", "A stranger's key"],
      ["checkout_ownerClassicalKeyOnly", "Owner's ECDSA key only"],
      ["checkout_failsAfterBridge", "Signed order that fails after the bridge call"],
      ["checkout_replay", "Replay"],
    ]),
  },
  {
    title: "3. PQ Passport registry (Klowor2002, MIT)",
    note: "An adoption example: its classical assessor role is the project's design, not a bug.",
    diff: "docs/diffs/retrofit-3-pq-passport.diff",
    txs: txs(a5, [
      ["passport_signedAttest", "Assessor's signed attestation"],
      ["passport_strangersKey", "A stranger's key"],
      ["passport_assessorClassicalKeyOnly", "Assessor's ECDSA key only"],
      ["passport_ownerClassicalKeyOnly", "Owner's ECDSA key only"],
      ["passport_replay", "Replay"],
    ]),
  },
].map((r) => ({ ...r, diff: read(r.diff) }));

writeFileSync("site/dist/retrofits.json", JSON.stringify(retrofits));
