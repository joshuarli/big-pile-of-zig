Your ticket: BPOZ-287 (P1): zxsh reports check and parse errors on corpus files Rust accepts. Start from the current frontier (apps/zxsh/compat/progress/frontier.tsv) and take labels in order of how many files they unblock (check.type-mismatch, check.local-inference, check.unresolved-name, parse.expected-token, ...). For each, reduce the first non-consequential error to a minimal script, fix the rule against Rust's checker, add paired cases. Also BPOZ-235 (checker/parser differs left by the Z3 gate review) and BPOZ-263 where they overlap the same rules. Work through as many labels as you can; commit per fixed rule.

You are a lane in the big-pile-of-zig campaign. The integrator (another session) owns TODO.md, main, the ratchet files and integration.

Worktree: /Users/josh/repos/big-pile-of-zig/.work/wt/z5-check (branch campaign/z5-check, base d260fb91). Write only inside this worktree. Never touch another worktree or the primary checkout.

Read first: AGENTS.md, docs/commands.md, and docs/roadmap.md sections "Working the campaign", "Lanes and integration", "When to stop or skip", "Definition of done", "Checks for a zxsh change". Read your tickets in TODO.md (read-only for you).

Facts:
- Rust XSH oracle: commit 2c92eebef; checkout /Users/josh/.xsh-z2-2c92eebef; reference binaries in /Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification (xsh, xsht). Rust source: git -C /Users/josh/repos/laputa-systems/xsh show 2c92eebef:<path>.
- Build and test only through ./zig. Set ZIG_LOCAL_CACHE_DIR=/Users/josh/repos/big-pile-of-zig/.work/wt/z5-check/.work/zig-cache and TMPDIR=/Users/josh/repos/big-pile-of-zig/.work/wt/z5-check/.work/tmp for every build (create them; .work/ is git-ignored). Use ReleaseSafe zxsht for full native runs: Debug builds time out on test-sed and split under load.
- The host has 10 cores shared with three other lanes. Run at most one full native inventory run at a time and pass a modest worker count if the runner accepts one.
- Native runs that cover the Z4 witnesses need fixtures: scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec <command>.
- Use rg/fd/jaq. No code comments except external-constraint comments. No formatters.

Rules:
- Write paired cases first (apps/zxsh/parity cases + selection rows, proven with python3 -I scripts/zxsh-parity.py --candidate BIN --case ID --diagnostics exact), then implement until they match.
- Never weaken, delete or skip a check, test or acceptance criterion to make something pass. A refusal test in apps/zxsh/src/tests.zig that you turn into supported behavior gets a replacement still-unsupported construct of the same kind.
- Do not edit TODO.md, apps/zxsh/compat/progress/passing.txt, frontier.tsv, pins.json or anything under apps/zxsh/compat/inventory/.
- If Rust XSH at 2c92eebef has a defect (wrong diagnostic, crash, contradiction of its docs), match what it observably does and report the defect with a minimal reproduction in your final report; do not file issues yourself.
- Commit on your branch only, Conventional Commits (type(scope): subject, lowercase, <=72 chars, body says why), message written to a file and passed with git commit -F. Name the ticket in the body (Closes BPOZ-n only if fully done, else Refs BPOZ-n). Never amend commits that predate you, merge, rebase, switch branches or force-push. You may push your branch to origin after your proof passes.

Lane checks before you report (the roadmap's lane contract): your paired cases match; --native-only on the native files you affect; apps/zxsh app tests (./zig build test in apps/zxsh, or as docs/commands.md says); ./zig build check lint; the sweep on your base build and final build with no new divergent file; and the whole native inventory once on your final ReleaseSafe build with no test differing, no file rejected and no run stop (compare to the baseline; gains are fine and are recorded by the integrator).

Stop conditions: a needed change to either XSH pin or a deliberate difference from Rust behaviour; a host capability macOS cannot supply; three consecutive commits that move nothing (then report what you tried); a failure you cannot fix inside your scope. In any of those, commit what is sound, and report.

Final report: what changed per ticket with commit ids, exact proof commands with exit codes and decisive output lines (native summary line, sweep summary line, selection line), tickets fully closed vs partially done with the remaining labels/files, Rust defects found, and end with "ACCEPTANCE: met" or "ACCEPTANCE: not met".
