## Common lane contract (zxsh Z2 campaign, big-pile-of-zig)

You are a writer lane in the Z2 campaign of `zxsh`, the Zig reimplementation of the XSH shell language at /Users/josh/repos/big-pile-of-zig (apps/zxsh). Base revision: main at 0e2139f3.

**Your worktree is the ONLY place you may write**: WORKTREE (branch BRANCH). Never write in /Users/josh/repos/big-pile-of-zig itself, other worktrees, or the Rust XSH reference checkouts. Commit only on BRANCH; never merge, rebase, amend pre-existing commits, switch branches, push other refs, or force-push. Do not edit TODO.md or docs/roadmap.md (the integrator owns them); put anything worth filing in your final report.

Read first: WORKTREE/AGENTS.md, docs/roadmap.md sections "Working the campaign", "When to stop or skip", "Definition of done", "Checks for a zxsh change", "Progress ratchet" and the Z2 gap owners table; apps/zxsh/README.md ("Supported subset", "Inference", "Differences from XSH"). Look at recent commits (`git log -20 --stat -- apps/zxsh`, e.g. `git show acf7329e`) for the conventions: paired cases in apps/zxsh/parity/cases/*.xsh registered in apps/zxsh/parity/selection.tsv (each must match Rust XSH exactly: stdout, stderr diagnostics structurally, status), refusal tests in apps/zxsh/src/tests.zig, README updates for newly supported behaviour.

### Goal
Make the target test IDs below pass UNCHANGED (they are recorded as `passed` on macOS in Rust XSH at pin 389b6ab570f1ac8dd39645d4c909af0413895908). zxsh must match what Rust XSH observably does, including diagnostics in nested scripts that tests assert on. Implement the language features properly in the checker/lowering/eval/verifier; no special-casing of test text, no hacks keyed to file names, no hidden fallbacks, no loosened contracts. Never edit apps/zxsh/compat/pins.json, apps/zxsh/compat/inventory/, or *.closing.txt.

### Loop
- Build: `cd WORKTREE/apps/zxsh && ../../zig build` (binaries in WORKTREE/apps/zxsh/zig-out/bin/{zxsh,zxsht}). Only build through `./zig` / `../../zig`.
- Run a target file against the target tree (read-only; do not modify it): `cd /Users/josh/repos/big-pile-of-zig/.work/tmp/xsh-oracle/rev-389b6ab570f1ac8dd39645d4c909af0413895908 && WORKTREE/apps/zxsh/zig-out/bin/zxsht test tests/xsh/<file>.xsh`. `zxsht check FILE` lists all refusals.
- Rust XSH reference binary (for probing what Rust does with a small script): `/Users/josh/repos/big-pile-of-zig/.work/tmp/xsh-oracle/rev-389b6ab570f1ac8dd39645d4c909af0413895908/target/*/verification/xsh` (find the exact path with `ls`). Write probe scripts under WORKTREE/.work/tmp/, never /tmp.
- Write the paired cases first for each behaviour you add (positive and the relevant rejection/failure), then implement.

### Checks before each commit (all must pass; run from WORKTREE)
```
./zig build check
./zig build lint
(cd apps/zxsh && ../../zig build test)
./zig build gate-z0
./zig build zxsh-parity
```
zxsh-parity takes ~4 min and runs the progress ratchet; when you made progress it exits 1 reporting new ids/lower gaps: record them in the same commit with
`python3 -I scripts/zxsh-parity.py --native apps/zxsh/zig-out/bin/zxsht --update-baseline` and the same with `--frontier --update-baseline`, then rerun `./zig build zxsh-parity` until exit 0. A lost pass or a file gaining gaps is a regression to fix, never to record. Exit 2 is a setup error: fix the environment and rerun. Other lanes run in parallel on this host; if a step fails from load or timeouts, rerun it once before concluding.

### Commits
Conventional Commits (`feat(zxsh): ...`, lowercase imperative subject <= 72 chars), body says why plus what the ratchet moved (ids, frontier total old -> new) and the gates run, and ends with the line
`Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. One coherent change per commit, each passing the checks. No code comments (see the working contract: only quirks of external deps/protocols). Don't run formatters. Use `rg`/`fd`, not grep/find.

### Stop conditions
- Stop and report if a target behaviour requires changing a pin or inventory, or a deliberate difference from Rust XSH (e.g., Rust refuses/crashes on something its docs accept: match Rust, record input/output in your report).
- After three consecutive commits that move neither passing.txt nor frontier.tsv, stop and report what you tried.
- If something another lane plausibly owns blocks you (listed below), record it and continue with the rest.

### Final report
List commits (sha + subject), which target IDs now pass, ratchet numbers, the exact proof commands with exit codes, anything left failing with the smallest open question, and suspected Rust XSH defects. End with `ACCEPTANCE: met` or `ACCEPTANCE: not met`.

Parallel lanes (each in its own worktree; do not implement their constructs unless your target needs them; if you must, keep it minimal and say so): B typing-higher-order-contracts + guarded-requirements (callback parameters used as data, calling local callable values with named args/defaults, env overlay); C full-inference-callables (`??`, `?.`, error fallback blocks and errdefer on inferred values, BPOZ-164 value blocks under annotations); D full-inference-pipeline-inputs + full-inference-stream-effects (streams in Result, stream aliases, named spreads, iterating fallible iterables); E typing-imported-pure (core/lib/system_report.xsh and core/lib/sys_source.xsh must check clean: json.set/get/remove/decode, schema arguments, record fields, Err). numeric-aggregate-regressions already landed on main (0e2139f3).
