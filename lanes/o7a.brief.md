# Lane: zig-build ownership O7a — product contract and reproducible baseline

You are a Codex expert lane. Work only in the worktree below. ZXSH has priority on this Mac; do heavy work on Lisa.

## Where you work
- Repository: /Users/josh/repos/laputa-systems/zig-build (GitHub laputa-systems/zig-build, default branch master).
- Your worktree: /Users/josh/repos/laputa-systems/zig-build/.work/wt/o7a on branch spike/o7a-baseline, created from origin/spike/ownership at 6e9eea385697d3c50e9efd29db14d245cbe779b1. Write only here (plus scratch under its .work/tmp and the archive copies named below). Set TMPDIR to that .work/tmp.
- You may commit on spike/o7a-baseline and push that branch. Never push master or another ref, never force-push, never amend, rebase, merge or switch branches. The parent integrates and updates master's roadmap Status.

## Read first
1. master's docs/roadmap.md (git show origin/master:docs/roadmap.md): Status, "First product contract", "Delivery stages", "Coordination with ZXSH", "Recovery of historical checkpoints", and the O7 row. This default-branch roadmap governs scope; your branch's older roadmap notes do not override it.
2. Your branch's spike/ownership/ README, design.md, build-entry.md, RESULTS.md and air/structured_corpus.py, score/.
3. BPOZ's "Zig ownership consumer lane": git -C /Users/josh/repos/big-pile-of-zig show main:docs/roadmap.md.

## Outcome: O7a only
Deliver what the O7a row requires, on the fixed R1–R3 pilot (std.ArrayList, stdx.intern.Pool, multi-leaf stdx.btree, existing SQLite client pairs as foreign-boundary cases) at BPOZ 391776fbe460fc7d252ddd8ed22fec0d6f8a3aaa:
1. A versioned pilot/profile manifest committed under spike/ownership/ naming the exact source cases, generic instances, compilation roots, imported closure, target (native x86-64 Linux), mode (Debug), contracts, compiler binary and patches, checker revision, BPOZ pin and budgets.
2. Recover the complete version 18 fixture and client captures and receipts. The roadmap says they are under ~/.local/share/campaign-archives/zig-build/2026-12-05 on Lisa and the coordinator Mac. The Mac has NO such directory. Lisa (ssh Lisa; non-login commands must set PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin; use BatchMode and ConnectTimeout) has 2026-12-03 and 2026-12-05 with capture-v16, capture-v17, receipts-stack-v17, receipts-v16, stage1-v17-d34da2f7 and stage1-v18-bca0c499; a capture-v18 directory was not visible at the top level. Verify identities and digests rather than assuming. A missing input is a failure to report, not an exclusion.
3. Replay the recorded checker and the selected O7 candidate against the same inputs, preserving archived baseline verdicts, rules and spans immutably; classify each candidate difference without rewriting the original receipt. Candidates to reconcile: spike/ownership 6e9eea38 (version 18 matrices), spike/o7-export-v19 0c1b5d7c (needs native qualification; exporter changes need a version 19 native Linux Stage 1 and new complete captures), and the parked wip branches spike/o7-loop-acceleration, spike/o7-summaries, spike/o8-values (unverified; run and review before relying on them).
4. Record a durable location and digest for captures so one private host directory is not the only recovery path: mirror the verified bundle to the coordinator Mac at ~/.local/share/campaign-archives/zig-build/2026-12-05 (Mac free disk must stay above 16 GiB; check with agent-disk-pressure status first) and record SHA-256 digests in the committed manifest. Do not publish captures to GitHub or any external service.

## Rules
- No heavy compiler build (Stage 1 or similar) unless every required input for it exists; if a rebuild is needed, stop and report the exact recipe, executor and inputs instead of starting it. Cap each process at 4 GiB as the recipes say. On Lisa, Stage 1 builds run in the pinned offline container per the recipe.
- On this Mac, run only light Python (replay/unit tests) and never more than 2 concurrent processes; a ZXSH qualification is running here.
- Do not regenerate a historical manifest to hide revision drift. Do not create a second checker. Do not weaken, delete or skip a check, control or failing case; known wrong acceptances stay visible.
- Conventional Commits (type(scope): subject, ≤72 chars, lowercase imperative), body explains why, end each message with: Co-Authored-By: Codex <noreply@openai.com>. Write messages to a file under .work/tmp and use git commit -F. No code comments except external constraints.
- Use rg/fd/jaq. POSIX sh. Never pkill/killall; stop only processes you started.
- Two failed attempts at the same slice with no new approach: stop and report the cause and retry condition.

## Report (final message)
Per the roadmap: candidate identities, pilot build acceptance, known wrong acceptances, unproven reasons, trust and cost, and the next smallest gate. List what was recovered (path, digest), what is missing, the commits on spike/o7a-baseline, exact proof commands with exit codes and decisive output, and end with ACCEPTANCE: met or ACCEPTANCE: not met.
