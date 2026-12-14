Your tickets: the open remainder of BPOZ-266 and BPOZ-277, as the z5-adapters lane left them. (1) TLS 1.2: apps/zxsh/parity cases from aa08c881 (tls12-only.tsv) show Rust negotiating TLS 1.2 and returning HTTP 200 where zxsh refuses negotiation; make zxsh's client negotiate TLS 1.2 as Rust does, using libs/tls. (2) /etc/laputa/trust-policy handling as Rust does it. (3) Non-CA trust anchor (non-ca-anchor.tsv): Rust accepts a leaf supplied as an explicit anchor, zxsh rejects it; read Rust's trust code at the pin and match its exact acceptance rule, no broader. (4) gzip length (gzip-length.tsv): Rust emits 79 bytes and zxsh 80 for the same 2,048-byte TAR; find which header or deflate choice differs and match it. This is trust-sensitive code: never widen acceptance beyond Rust's rule, keep every rejection test, and add a rejection case beside each acceptance case. The owner deferred all performance work.

You are a lane in the big-pile-of-zig campaign. The integrator (another session) owns TODO.md, main, the ratchet files and integration.

Worktree: /Users/josh/repos/big-pile-of-zig/.work/wt/z5-tls (branch campaign/z5-tls, base 7c44764f). Write only inside this worktree. Never touch another worktree or the primary checkout.

Read first: AGENTS.md, docs/commands.md, and docs/roadmap.md sections "Working the campaign", "Lanes and integration", "When to stop or skip", "Definition of done", "Checks for a zxsh change". Read your tickets in TODO.md (read-only for you).

Facts:
- Rust XSH oracle: commit 2c92eebef; checkout /Users/josh/.xsh-z2-2c92eebef; reference binaries in /Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification (xsh, xsht). Rust source: git -C /Users/josh/repos/laputa-systems/xsh show 2c92eebef:<path>.
- Build and test only through ./zig. Set ZIG_LOCAL_CACHE_DIR=/Users/josh/repos/big-pile-of-zig/.work/wt/z5-tls/.work/zig-cache and TMPDIR=/Users/josh/repos/big-pile-of-zig/.work/wt/z5-tls/.work/tmp for every build (create them; .work/ is git-ignored). Use ReleaseSafe zxsht for full native runs: Debug builds time out on test-sed and split under load.
- The host has 10 cores shared with about eight other lanes. Run every build through /Users/josh/repos/big-pile-of-zig/.work/lanes/build-slot.sh <command> and every full native inventory run and sweep through /Users/josh/repos/big-pile-of-zig/.work/lanes/native-slot.sh <command>. A timeout seen only in a loaded full run is not your defect; confirm by rerunning that file alone.
- Native runs that cover the Z4 witnesses need fixtures: scripts/zxsh-ssh-fixture.sh exec scripts/zxsh-h2-fixture.sh exec <command>.
- Use rg/fd/jaq. No code comments except external-constraint comments. No formatters.

Rules:
- Write paired cases first (apps/zxsh/parity cases + selection rows, proven with python3 -I scripts/zxsh-parity.py --candidate BIN --case ID --diagnostics exact), then implement until they match.
- Never weaken, delete or skip a check, test or acceptance criterion to make something pass. A refusal test in apps/zxsh/src/tests.zig that you turn into supported behavior gets a replacement still-unsupported construct of the same kind.
- Do not edit TODO.md, apps/zxsh/compat/progress/passing.txt, frontier.tsv, pins.json or anything under apps/zxsh/compat/inventory/.
- If Rust XSH at 2c92eebef has a defect (wrong diagnostic, crash, contradiction of its docs), match what it observably does and report the defect with a minimal reproduction in your final report; do not file issues yourself.
- Commit on your branch only, Conventional Commits (type(scope): subject, lowercase, <=72 chars, body says why), message written to a file and passed with git commit -F. Name the ticket in the body (Closes BPOZ-n only if fully done, else Refs BPOZ-n). Never amend commits that predate you, merge, rebase, switch branches or force-push. You may push your branch to origin after your proof passes.

Also run ./zig build test-unit -Dmodule=tls and -Dmodule=http when you touch those libraries. Lane checks before you report (the roadmap's lane contract): your paired cases match; --native-only on the native files you affect; apps/zxsh app tests (./zig build test in apps/zxsh, or as docs/commands.md says); ./zig build check lint; the sweep on your base build and final build with no new divergent file; and the whole native inventory once on your final ReleaseSafe build with no test differing, no file rejected and no run stop (compare to the baseline; gains are fine and are recorded by the integrator).

Stop conditions: a needed change to either XSH pin or a deliberate difference from Rust behaviour; a host capability macOS cannot supply; three consecutive commits that move nothing (then report what you tried); a failure you cannot fix inside your scope. In any of those, commit what is sound, and report.

Final report: what changed per ticket with commit ids, exact proof commands with exit codes and decisive output lines (native summary line, sweep summary line, selection line), tickets fully closed vs partially done with the remaining labels/files, Rust defects found, and end with "ACCEPTANCE: met" or "ACCEPTANCE: not met".
