// Copies the three Solidity files from the repository into this package, so the
// published code is exactly the code the tests run against.
import { cpSync, mkdirSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const src = join(here, "..", "..", "contracts");
const out = join(here, "contracts");
rmSync(out, { recursive: true, force: true });
mkdirSync(join(out, "interfaces"), { recursive: true });
for (const f of ["PQGuard.sol", "PQPrecompiles.sol", "interfaces/IQorePQC.sol"]) cpSync(join(src, f), join(out, f));
