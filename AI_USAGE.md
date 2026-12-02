# AI usage

## Workflow

- A Claude chat (Claude Opus 5.5) helped with research and the plan, and
  coordinated the build.
- Claude Code with Claude Sonnet 5.5 wrote the code, milestone by milestone. Each
  milestone had an acceptance check (tests, live testnet transactions) that had to
  pass and be shown.

## Generated work

- The library (`OnlyPQ`, `PQPrecompiles`) and its adversarial tests
- The Foundry kit (precompile mocks, real ML-DSA-87 signatures)
- The three retrofits and the before/after demo vaults
- The attack-matrix page
- Its relay and the testnet scripts
- Drafts of the documentation

## Human contribution

Chose the idea and the name; reviewed the plan; made the call to change direction
when testing disproved the first premise; approved every server deployment and
every public GitHub issue; phone-tested the live demo on mobile data and directed
the UX fixes.

## Mistakes

- The first plan assumed QoreX's automatic signing windows were unscoped, so a
  stolen classical key alone could drain a vault. Testing on testnet disproved
  it: automatic windows are scoped and close after one transaction. The project
  was refocused on the real gap: contracts that check post-quantum signatures
  against a key the caller supplies.
- The demo's "send all" first failed: the gas limit was too low for the largest
  call. A local end-to-end run caught it.
- The page's transaction links first opened the mainnet explorer ("not found").
  A check of the live page caught it.
