// Real ML-DSA-87 for Foundry tests, called through vm.ffi.
//   keygen <seed32>             -> public key
//   sign   <seed32> <message>   -> signature
//   verify <pubkey> <message> <signature> -> 0x01 | 0x00
import { mldsa87 } from "@qorechain/pqc";

const bytes = (hex) => Uint8Array.from(Buffer.from(hex.replace(/^0x/, ""), "hex"));
const out = (b) => process.stdout.write("0x" + Buffer.from(b).toString("hex"));
const [cmd, a, b, c] = process.argv.slice(2);

if (cmd === "keygen") out(mldsa87.keygen(bytes(a)).publicKey);
else if (cmd === "sign") out(mldsa87.sign(mldsa87.keygen(bytes(a)).secretKey, bytes(b)));
else if (cmd === "verify") out([mldsa87.verify(bytes(a), bytes(b), bytes(c)) ? 1 : 0]);
else {
  console.error(`unknown command ${cmd}`);
  process.exit(1);
}
