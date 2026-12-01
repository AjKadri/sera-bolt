// Runs the attack tests with the guard removed (SERA_UNGUARDED=true) and
// checks that every `test_attack_*` FAILS and every `test_ok_*` still passes.
import { spawnSync } from "node:child_process";

const run = spawnSync("forge", ["test", "--match-contract", "AttackMatrixTest|QDayVaultTest|CallerKeyVaultTest|CrossVmCheckoutTest|PQPassportTest", "--json"], {
  env: { ...process.env, SERA_UNGUARDED: "true" },
  encoding: "utf8",
  maxBuffer: 1 << 28,
});
const start = run.stdout.indexOf("{");
if (start < 0) {
  console.error(run.stderr || run.stdout);
  process.exit(1);
}

let attacks = 0;
let ok = 0;
let wrong = 0;
for (const [suite, { test_results }] of Object.entries(JSON.parse(run.stdout.slice(start)))) {
  console.log(`\n${suite} (guard removed)`);
  for (const [name, result] of Object.entries(test_results)) {
    if (result.status === "Skipped") {
      console.log(`  SKIP ${name}`);
      continue;
    }
    const passed = result.status === "Success";
    const isAttack = name.startsWith("test_attack_");
    isAttack ? attacks++ : ok++;
    if (passed === isAttack) wrong++;
    const why = passed ? "" : `  ${String(result.reason).slice(0, 90)}`;
    console.log(`  ${passed ? "PASS" : "FAIL"} ${name}${why}`);
  }
}
console.log(`\n${attacks} attack tests must fail, ${ok} control tests must pass; ${wrong} did not.`);
process.exit(wrong === 0 && attacks > 0 ? 0 : 1);
