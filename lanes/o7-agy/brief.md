# Lane: zig-build ownership checker, O7b B-tree scaling slice

You are an expert lane run by a coordinator. Work only where stated. Do not use browser control, web search, image generation, scheduling or messaging tools; you have no reason to.

## Where you work
- Repository laputa-systems/zig-build. Your worktree: /Users/josh/repos/laputa-systems/zig-build/.work/wt/o7a (current directory), branch spike/o7a-baseline at 14370ce49252dc7c358c270d86e79f527abd734d (equal to origin/spike/ownership). Write only here; scratch in its .work/tmp (set TMPDIR there).
- Commit on spike/o7a-baseline and push that branch only. Never force-push, amend, rebase, merge, switch branches or push another ref.
- Executor for heavy work: ssh Lisa (x86-64 Linux, idle). Non-login ssh commands must set PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin; use -o BatchMode=yes -o ConnectTimeout=10. On this Mac run at most 2 concurrent processes (another project's qualification runs here). Never pkill/killall; stop only processes you started.

## Read first
1. git show origin/master:docs/roadmap.md: Status, "First product contract", "Delivery stages" (row O7b), "Coordination with ZXSH", the O7 row.
2. spike/ownership/README.md, design.md, pilot/README.md, pilot/v2.md, pilot/v3.md (replay recipes, private archive paths and digests on Lisa and this Mac under ~/.local/share/campaign-archives/zig-build/2026-12-05/).
3. The previous lane's final report: .work/tmp/prev-lane-report.md. It records the attempts so far, measurements, controls and the proof commands it used.

## State
The pilot's 40-key B-tree variant is accepted within the unchanged 200,000-visit budget (75,818 visits). The 1,000-key variant stops at key 81 with unproven(budget:visits). Profiling charged ~199k inclusive visits to put and ~85k exclusive to refit; indexed updates still execute each sibling's individual effects, and neither put nor refit gets a reusable whole-call summary. Two approaches were tried and are recorded (exact aggregate contexts; bounded admission plus indexed-update summaries).

## Task
Implement the next approach: a range-write summary for repeated sibling updates in put/refit, guarded by the actual memory read footprint and field-parent provenance, so a whole range of those effects can be reused while still invalidating when a child changes or dies. Goal: the 1,000-key variant accepted within the same budget.

Hard constraints:
- Do not raise the visit budget, add named-API branches or corpus permissions, or widen trust (client trust is 20, ceiling 16; it must not grow).
- All 112 historical exports keep their verdicts, rules, spans and unproven reasons (compare_core.jaq recipe). The permission-free freed-pointer pair keeps its R1 rejection at the original spans and its valid acceptance. The five strict R4 wrong acceptances stay visible; do not weaken or remove any test, control or failing case.
- Air and score unit suites pass (currently 400 and 34).
- Do not read or use branch spike/o7-independent-client.

If it lands, continue in order: an ArrayList growth invariant that keeps retained pointers invalidated, then body-derived intern allocation and table effects. One verified slice per commit; push after each. Two failed attempts at the same slice with no materially new approach: stop and report the cause and retry condition.

Commits: Conventional Commits (type(scope): subject, lowercase imperative, at most 72 chars), body explains why, message written to a file under .work/tmp and committed with git commit -F, ending with the line: Co-Authored-By: Gemini <noreply@google.com>. No code comments except external constraints.

## Report (final message)
Per slice: commits, attempt results, visits/applications/reuse/fallbacks/wall/peak RSS for 2/40/1000 keys, pilot acceptance (fixtures, clients, variants by family), trust, known wrong acceptances, unproven reasons, exact proof commands with exit codes and decisive output, the next smallest gate, and end with ACCEPTANCE: met or ACCEPTANCE: not met (for O7b).
