# Agent rules

From section 10 of the build plan.

- No task is done without its check output.
- Commit after each verified milestone (Conventional Commits). No `Co-Authored-By`
  or any other AI attribution lines.
- Secrets and handoff notes stay out of git.
- `HANDOFF.md` is updated after each milestone.

## Project rules

- Work milestone by milestone. A milestone is done only when its acceptance check
  has been run and its output shown.
- Testnet accounts are generated in code. Never ask for or use a personal
  wallet's recovery phrase.
- A real QoreChain bug goes in `BUGS.md` with tx hashes. Nothing is posted publicly.
- Write "Sera Bolt" in full, never "Sera" alone.
- Licence: Apache-2.0. Credit the build-before-qday workshop code in the README.
