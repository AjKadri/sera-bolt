// Puts the story copy (site/story.copy.json) into the demo page.
import { readFileSync, writeFileSync } from "node:fs";

const read = (f) => JSON.parse(readFileSync(f, "utf8"));
const copy = read("site/story.copy.json");
const recorded = { fund: read("evidence/a2.json").contracts.callerKeyVault.deployTx };
const json = (v) => JSON.stringify(v).replace(/</g, "\\u003c");
const page = "site/dist/public/demo.html";
writeFileSync(page, readFileSync(page, "utf8").replace("__COPY__", () => json(copy)).replace("__RECORDED__", () => json(recorded)));
