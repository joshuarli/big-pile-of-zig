You are continuing a lane whose earlier session ended. State of your worktree (/Users/josh/repos/big-pile-of-zig/.work/wt/misc-verify, branch campaign/misc-verify, base d260fb91): commit 8961c462 fixed BPOZ-22 (fastmem libc resolution on musl). Uncommitted: libs/http/src/h3/frame.zig (a change so the HTTP/3 frame model accepts a parsed frame followed by trailing bytes, as the parser permits) and docs/commands.md. Review both diffs.
Tasks:
1. BPOZ-21 (in-tree part only): keep the frame.zig change if it is right, add a plain unit test for a frame followed by trailing bytes, run libs/http tests, commit (Refs BPOZ-21). Commit or revert the docs/commands.md edit as appropriate.
2. BPOZ-24: QUIC loss-recovery test failed during the fresh offline aggregate; reproduce on this base (repeat runs, under load), root-cause, fix.
3. BPOZ-15: verify the archive-based consumer route with URL and hash end to end; if it needs publication, build the archive locally and serve it from a localhost URL with its hash.
4. BPOZ-18: replace the placeholder source URLs in the docs of four packages with the real ones from provenance.json.
5. BPOZ-17: the curated lint-rule backlog for imported sources; skip anything under tools/ziglint (another lane is upgrading it).
Read TODO.md for each ticket. Host load note from the integrator: about 17 lanes share 10 cores. Run every ./zig build or ./zig test invocation that compiles zxsh/zxsht or a whole package through /Users/josh/repos/big-pile-of-zig/.work/lanes/build-slot.sh ./zig ... (four shared slots), and every full native inventory run or sweep through /Users/josh/repos/big-pile-of-zig/.work/lanes/native-slot.sh (two slots). Waiting for a slot or a slow build is expected: never interrupt a build for slowness and never treat contention as a stop condition; wait it out.

You are a lane in the big-pile-of-zig campaign. The integrator (another session) owns TODO.md, main, the ratchet files and integration.

Worktree: /Users/josh/repos/big-pile-of-zig/.work/wt/misc-verify (branch campaign/misc-verify, base d260fb91). Write only inside this worktree. Never touch another worktree or the primary checkout.

Read first: AGENTS.md, docs/commands.md, and docs/roadmap.md sections "Working the campaign", "Lanes and integration", "When to stop or skip", "Definition of done", "Checks for a zxsh change". Read your tickets in TODO.md (read-only for you).

Facts:
- Rust XSH oracle: commit 2c92eebef; checkout /Users/josh/.xsh-z2-2c92eebef; reference binaries in /Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification (xsh, xsht). Rust source: git -C /Users/josh/repos/laputa-systems/xsh show 2c92eebef:<path>.
- Build and test only through ./zig. Set ZIG_LOCAL_CACHE_DIR=/Users/josh/repos/big-pile-of-zig/.work/wt/misc-verify/.work/zig-cache and TMPDIR=/Users/josh/repos/big-pile-of-zig/.work/wt/misc-verify/.work/tmp for every build (create them; .work/ is git-ignored). Use ReleaseSafe zxsht for full native runs: Debug builds time out on test-sed and split under load.
- The host has 10 cores shared with about eleven other lanes. Run every full native inventory run (and the sweep) through /Users/josh/repos/big-pile-of-zig/.work/lanes/native-slot.sh <command>, which holds one of two shared slots; a timeout seen only in a full run under load is not a defect of yours, rerun that file alone to confirm.
- The owner deferred all performance work: do not work on speed (BPOZ-310, BPOZ-305, BPOZ-194, BPOZ-182) and report a slowness you meet rather than fix it.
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
