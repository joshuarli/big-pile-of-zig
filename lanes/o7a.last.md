## Goal

Complete the O7b aggregate-summary retry within the existing 200,000-visit budget.

**The 40-key case improved to 75,818 visits. The 1,000-key case reached key 81 and remains unproven.** Both authorized attempts are exhausted.

## Done

Two verified commits pushed to `spike/o7a-baseline` from `567b90e`.

| Commit | Result |
|---|---|
| `15667d2` | Preserves distinct sibling lifetimes on single loop exits. Restores a definite R1 rejection lost during generation normalization. |
| `14370ce` | Specializes repeated integer aggregates and derives reusable indexed-update summaries from checked loop bounds. |

Remote HEAD verified at `14370ce49252dc7c358c270d86e79f527abd734d`. Worktree clean.

### Attempt results

| Attempt | 40 keys | 1,000 keys |
|---|---:|---|
| Integrated baseline | Accepted, 90,889 visits | Budget exhausted at key 71 |
| 1 — exact aggregate contexts | Accepted, 91,450 | Budget exhausted at key 66 |
| 2 — bounded admission and indexed updates | **Accepted, 75,818** | Budget exhausted at key 81 |

Attempt one displaced useful scalar specializations with changing aggregate arguments. Attempt two corrected that cache pressure and summarized repeated indexed updates while retaining their reads, calls, stores and lifetime checks.

Neither `put` nor `refit` acquired a reusable whole-call summary.

### Cost and reuse

Final permission-free general profile on Lisa, default mode.

| Keys | Visits | Applications | Reused | Fallbacks | Indexed updates | Wall | Peak RSS |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 2 | 2,117 | 23 | 15 | 85 | 3 | 48.0 s | 118.9 MiB |
| 40 | 75,818 | 1,925 | 1,840 | 1,770 | 1,324 | 157.9 s | 121.4 MiB |
| 1,000 | 200,001 | 4,800 | 4,635 | 5,139 | 3,254 | 199.0 s | 120.6 MiB |

Strict mode produced identical verdicts and visit counts. Wall times are observational on the shared host.

The 40-key general profile used **16.6% fewer visits**. The default scorer improved from 135,499 to 120,935 visits.

### Pilot acceptance and controls

| Check | Result |
|---|---|
| Historical fixtures | 96/96 preserved |
| Historical clients | 16/16 preserved |
| Permission-free variants | 31/57 accepted, unchanged |
| B-tree variants | 12/15 accepted |
| Intern variants | 0/15 accepted |
| SQLite variants | 19/27 accepted |
| Trusted client declarations | 20 in each mode, ceiling 16 |

All historical verdicts, rules, spans and reasons matched. The permission-free freed-pointer control rejected under R1 at the original `16:30–33`, `18:22–27` and `19:13–16` spans. Its valid counterpart passed. Each used three declarations.

The five strict R4 wrong acceptances remain visible.

- `e0499_two_mut_refs_invalid`
- `e0502_shared_mut_invalid`
- `e0503_switch_borrowed_invalid`
- `e0503_use_while_mut_invalid`
- `e0506_assign_while_ref_invalid`

`e0499_element_refs_valid` remains unproven. The default block-scope invalid control still rejects under R1.

Other unresolved reasons include B-tree field-parent provenance and vector operations, intern allocation and table effects, and SQLite receiver, external-boundary and error-refinement effects.

### Candidate identities

- Checker `14370ce49252dc7c358c270d86e79f527abd734d`.
- AIR Git tree `fd8968b29ed1e43d09f03b7d8acbb9bed2d7acec`.
- Unchanged contracts tree `d4adeb0a6e3bb901220cf7387d6db2065877ba77`.
- Exporter `0c1b5d7cbab6c29ebc8f0479bf811552bcb79774`, version 19, native x86-64 Linux Debug.
- BPOZ `391776fbe460fc7d252ddd8ed22fec0d6f8a3aaa`.

Reused the private archives on Lisa and the coordinator Mac under `~/.local/share/campaign-archives/zig-build/2026-12-05/`.

| Archive | SHA-256 |
|---|---|
| `capture-v19.tar` | `5551ffd685e7561258b763f296fff3f4a5a8c3145e7b2b2719df654a0f76fa4f` |
| `variants-v19.tar` | `7610f93cf160bb6f1bcd31005ae4c7d864c916fabbca514c697f527e70432a6e` |

All four extracted manifest digests matched their pins. No compiler rebuild, new permission, named-API branch, trust expansion or historical receipt modification.

### Proof commands

Lisa ran the candidate in offline 4 GiB containers. `agCheck` contained the final checker source.

| Command | Exit | Decisive output |
|---|---:|---|
| `python3.15 -B -m unittest discover -s spike/ownership/air` | 0 | 400 tests passed |
| `python3.15 -B -m unittest discover -s spike/ownership/score` | 0 | 34 tests passed |
| `python3.15 -B attempt.py agg1 keys_1000` | 0 | Unproven, key 66, 200,001 visits |
| `python3.15 -B ag-trace.py agCheck keys_1000` | 0 | Unproven, key 81, 200,001 visits |
| `sh compare.sh agCheck agPair btree general clients` | 0 | R1 rejection and valid acceptance |
| `sh matrix.sh agCheck clients` | 0 | 16 exports |
| `sh matrix.sh agCheck fixtures` | 0 | 96 exports |
| `python3.15 -B agCheck/spike/ownership/air/visit_profile.py trees --configuration general --without-capabilities --jobs 1 --json agCosts.json` | 0 | Both modes profiled |
| `python3.15 -B agCheck/spike/ownership/score/score.py --corpus variants --replay fast --jobs 3 --out agScore` | 0 | 31 accepted, 26 unproven |
| `sh ag-strict.sh` | 1 | Five strict wrong acceptances |
| `git diff --check 567b90e HEAD` | 0 | Clean |
| `git ls-remote origin refs/heads/spike/o7a-baseline` | 0 | `14370ce49252dc7c358c270d86e79f527abd734d` |

The historical comparison exited 0 for both inventories, with `$n` set to 16 and 96 respectively.

```sh
jaq -sce --argjson expected "$n" \
  --slurpfile old ".work/tmp/capture-v19/$kind.jsonl" \
  -f spike/ownership/pilot/compare_core.jaq \
  ".work/tmp/agCheck.$kind.jsonl"
```

The full variant acceptance predicate exited **1**, returning `false`.

```sh
jaq -se 'length == 57 and (map(.id) | unique | length == 57)
  and all(.[]; .verdict == "accepted")' .work/tmp/agScore.jsonl
```

Python standards checks found no additional diagnostics against `567b90e` across the changed files. Existing findings remain at 216 ty diagnostics and 27 Ruff errors. Independent detached-worktree review was outside the authorized worktree scope.

## Next

The smallest remaining gate is a **range-write summary guarded by the actual memory read footprint and field-parent provenance**.

The 1,000-key profile charged 198,876 inclusive visits to `put` and 85,426 exclusive visits to `refit`. Indexed updates still execute each sibling’s individual effects. A future approach needs to prove when a whole range of those effects can be reused, including invalidation when a child changes or dies.

ArrayList and intern remain deferred under the requested ordering. I did not read the independent-client branch.

## Needs you

Authorization for a new approach after the two-attempt stop. Both completed commits are available for parent review.

ACCEPTANCE: not met