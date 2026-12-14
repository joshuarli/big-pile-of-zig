# Common lane brief (zxsh Z2)

Repository: big-pile-of-zig. zxsh (apps/zxsh) is a Zig port of XSH (Rust, laputa-systems/xsh).
Your assigned git worktree is the ONLY place you may write. Run everything from it. Base revision fe73e1d6.

Read first, in your worktree: AGENTS.md, docs/commands.md, apps/zxsh/README.md, and in docs/roadmap.md the sections
"Working the campaign" (through "Closing sets") and "Z2 — language and ownership".
Follow the Working Contract in your context. No code comments, no formatters, search with rg/fd, scratch under <worktree>/.work/tmp only.

Behavioral oracle: Rust XSH at the pinned target. Source, docs and tests:
<worktree>/.work/tmp/xsh-oracle/rev-389b6ab570f1ac8dd39645d4c909af0413895908 (a symlink shared by all lanes: read-only, never edit it).
Binary: .../rev-389b.../target/aarch64-apple-darwin/verification/xsh (already built).
When XSH's observed behaviour and any text disagree, XSH wins. Accepting what Rust refuses, or changing pins, inventory
or *.closing.txt, is forbidden. A construct zxsh cannot do yet must be refused as zxsh.unsupported, never as a false hard error
and never silently accepted.

Goal: every test id in your assigned unchanged XSH test files passes in zxsh and matches Rust, as far as you can get.
Work in coherent slices. For each slice: write failing cases first (apps/zxsh/src/tests.zig and, where it is a behaviour
Rust shows, paired cases under apps/zxsh/parity with an entry in apps/zxsh/parity/selection.tsv), implement across
parser/check/lower/verify/eval as needed (the verifier must reject malformed IR independently), then commit.
`./zig build zxsh-progress` shows what moved; `apps/zxsh/zig-out/bin/zxsht check FILE` and `zxsht test FILE` show
what is left in a file (run test files from the oracle tree the way scripts/zxsh-parity.py --native does).

Checks before every commit (from your worktree):
  ./zig build check
  ./zig build lint
  (cd apps/zxsh && ../../zig build test)
Before your final report also run `./zig build zxsh-parity` (about 4 minutes); every case must match and no recorded pass may be lost.
Do NOT commit changes under apps/zxsh/compat/progress/ and do not edit TODO.md or docs/roadmap.md: the integrator does that.
Never use --drop. If a recorded pass is lost, that is a regression to fix.

Commits: Conventional Commits (`feat(zxsh): ...`, lowercase imperative subject <= 72 chars, body says why),
ending with the line:
Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>
Commit only on your assigned branch. You may push that branch after checks pass; never force-push, merge, rebase,
switch branches or push another ref.

Stop conditions: all assigned tests pass; or a remaining test needs something forbidden above, a capability owned by a
later milestone (run/spawn/wait/cd process forms), or three consecutive commits move no test, frontier label or paired case.
A construct outside your assignment that another lane may own (listed in your brief) is not a stop: do the rest and record it.
If you find a defect in Rust XSH, describe it with a minimal reproduction in your report (do not file issues).

Final report: commits (sha + subject); per assigned file tests passing before/after; what remains and the exact reason;
any contract or behaviour change worth surfacing; exact check commands with exit codes; ACCEPTANCE: met or not met.
