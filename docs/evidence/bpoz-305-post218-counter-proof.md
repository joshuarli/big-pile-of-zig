# BPOZ-305 detached post-218 graph diagnostic

**Staged only. Do not activate until the coordinator verifies both required fresh exact native checkpoints and actual runner capacity.** This is not a production change, current promotion receipt, or timing measurement.

- Frozen baseline source 8dbf435a7395f410bd80535aa3b8144b60ff22da, tree `6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887`. The entire apps/zxsh subtree is byte-identical to a0989 (`5e5761f06feee5e1999771d5e2f634a74e840564`), including the original IR enum and lifecycle sites.
- Exact diagnostic overlay 46335fec777d06bba18ba027c05fcf4219469b48, tree `f1f4cfd6c3d4b7e9bd3326ee14d699c7c1a9ac6b`: only root build.zig and the net prior counter paths apps/zxsh/build.zig, apps/zxsh/src/eval.zig, apps/zxsh/src/eval_counts.zig. Same exact previously tested source blobs (package build `00ae6fe8b5026051a8a2c3ba8f467fa54b1d2376`, evaluator `038b098b5698ed883353b84dd17612acfc959e69`, counter module `8fe0c503934da9e4d758399b77e77e3f69b2dd54`; IR `d9291f818e9e2ae2e08e9eb478828042a70813b0`). prep_profile is unchanged. Old exact ON/OFF leaf controls and lifecycle receipt remain on dot/bpoz-305-eval-counters-diagnostic.
- Root diagnostic-only `-Dzxsh-eval-counters=true` affects only the install dependency consumed by zxsh-build. Default-off follows the exact preexisting dependency construction. Endings, parity, cross, experimental and other graph paths keep their old dependency calls. Flag is absent in default-off arm.
- Reuse actual baseline artifact 18027959571, run 52243238517, head a6bb58b5d8e21afa5e6d8c5df3168ee16765ac59, size 53,560,994, SHA-256 `17ecf9b601db66ce650fc5c03c6a0227ca3723ae9636e4279becabc65e6f1741`. Re-check exact archive/member names, recorded baseline tree/revision/native-tests/ReleaseSafe/static-musl/build status, and fixed three product hashes from the authenticated receipt. It is graph-build evidence, not native qualification. Reuse exact source-reference archive 17962940897, SHA-256 `5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5` only to restore the pinned reference worktree and binaries in the same baseline graph environment.
- Two new overlay builds only, independently checked-out exact sources, same original graph path `/srv/bpoz-q/bpoz`, ordinary UID/GID 1000, clean arm-specific HOME, native-tests=true, x86_64-linux-musl ReleaseSafe and controlled baseline source-revision stamp. Distinct actual source tree/revision receipts; stamp is deliberately controlled and not a provenance substitution. Pinned launcher verifies Zig 0.17.1 full payload. No third baseline build, no alternate direct-package profile, no full native suite. Same b293 image digest for ABI and compact functional controls; no host sysctl or additional distro package install needed for these compact controls. Record exact image/runtime tools/host and every arm command/status/hash; fixture is owned/pruned by exact runner label.
- Existing static-musl verifier and actual ELF .text SHA-256 comparison gate for baseline/off. Mismatch means hold strong feature-off-codegen claim, not discard legitimate functional evidence. Run prior exact controller cases (12 two-size ordinary controls, deadline, TERM, raw trace, coverage; compare all arm status/stdout/stderr/trace/coverage, require exclusive count output only in ON and repeat ordinary counters equal). No timing from instrumented builds; no public fuel knob was identified in exact evaluator. Additional native promotion and quiet matched-product timing are separate.
- Local staging validation: bash syntax, Python section/controller AST, YAML one-job/exact inert trigger/permissions all actual pass. No source compilation or hosted run at this revision during staging. Driver SHA-256 `b4dfddefadb3ca89625b26d6f9bd566fd7df8561053cc6d4851895c793e32fe5`, controller `896b1370f726bdb871cbfed58ef807a885f160828f483f26de2a2ede1a88dd02`, section verifier `d9408f8d6dec07b57f12181f49b232acc2cab024375c9e7d73829381243c39d9`; workflow `bf7ee075b0465482bf754c92110f4e33ae30a1142f5996c4295333f8ba0fe534`.

One coordinator activation: `dot/bpoz305-counter-post218-activate`, exact frozen driver `f9855d67e784db10e90482582f8e38326b66c922`, [Actions run 52434792043](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52434792043). It was queued at last verification; no outcome is asserted. A failed gate is retained, never transformed into performance or production success. No changes to the source pin, catalog or main.

## Source attribution before the counter run

Scope: the 64/4,096-item cases in this driver, directly descended from the
256 KiB exploratory witnesses. The 5.99× byte-at and 5.40× byte-iteration
figures remain historical CPU observations, not findings of this proof.

| Path | Exact implementation | What to test with counter deltas |
| --- | --- | --- |
| Indexed byte read | `eval.zig:28099–28103` writes an unboxed Int/none directly; `lower.zig:9536–9595` lowers the present fallback path through null test, branch and unwrap. | Byte-at and fallback opcode counts should scale with bytes even in the absence of list churn. Check where the repeated receiver is fetched and whether any owned-text events scale before ruling out retain/release. |
| Direct byte loop | `lower.zig:4094–4155` captures receiver/length once, then emits comparison, branch, bytes_get, scoped body, increment and jump. The raw byte becomes an Int through generic store (`eval.zig:28083–28088`), not a heap box. | Byte reads and loop administration should scale independently of any owned-text activity; a nonref store/release pair describes slot handling, not allocation. |
| Both forms | Checked arithmetic writes a primitive (`eval.zig:28545–28569`); compound writes use generic copying or global assignment (`lower.zig:3863–3882,3344–3349`; `eval.zig:28484–28502`). Ordinary dispatch enters the stop/worker/trace/coverage/deadline preamble (`eval.zig:27571–27613`); the counters distinguish queries from enabled paths. | Compare with range-sum and separate ordinary opcode overhead, scope/assignment, reference-bearing events and stop-path entry; do not infer time per event. |

Pinned Rust b293 has a source-retaining scalar cursor for direct byte iteration
(`src/runtime/eval/lowered_run.rs:4334–4405`, invoked in
`indexed_run/explicit_run.rs:5948–5971,10960–10968`). It does not construct
a list or clone the underlying Arc every byte, and it still services signals
and coverage on the loop route. It also has a typed byte-at-plus-fallback
operand (`indexed_run/values.rs:767–772,824–829` and
`lowered_ops.rs:846–857`). These are concrete contrast paths, not assumed
Rust runtime event counts for these exact scripts.

Calculate each steady-state rate as (count at 4,096 − count at 64) / 4,032.
Report dispatch and its opcode contributors, stop/worker queries and actual
pending-signal/worker entry plus deadline queries, plus separate nonref, borrowed-text,
owned-text and other-tag classes. Deadline-query counts include scope entry
with no timer; they do not count clock reads or actual deadline expiry. Do not add store_old and release as
independent events: a store includes release of the overwritten value.
For lists, report fresh/reuse and capacity/COW separately; the allocator
counters are not a heap-wide profile. These counts are entry-thread only.
No hardware timing, product speedup or performance ordering can be inferred
from this proof. Optimize only after the dynamic evidence; do not suppress
interruption, cleanup, trace or coverage to improve the microbenchmark.

The runnable controller is frozen at `f9855d67e784db10e90482582f8e38326b66c922`;
this source audit changes no controller or fixture. The two reference
checkpoints are now terminal, but protected-outcome disagreement still
blocks promotion. Any later detached count run remains independent of that
gate and requires an available runner.

## Run 52434792043: actual partial count evidence (2026-12-29 UTC)

Both exact native overlay builds succeeded, and the static musl ABI check
succeeded. The run's overall result is **FAILURE**, not qualification. The
functional proof observed the expected plain-output/status semantics for all
12 ordinary cases and repeat-on controls, deadline, TERM and raw trace;
its final coverage case exited 2 in the **baseline** arm with
`err[zxsh.unsupported]: coverage requires source statements with unambiguous checkpoints and no unmeasured branches or modules`.
The remaining coverage arms did not execute and no full summary.json was
written. The default-off .text gate would independently have rejected the
candidate: zxsh 14,677,465 → 14,677,449 bytes and zxsht 17,293,641 →
17,293,625 bytes, different hashes in both products; helper binary and .text
are exact. Do not attribute these differences to specific instructions
without the actual OFF executable; compact proof uploaded hashes only.

Artifact `18109463204`: 52,624 bytes, 191 unique ZIP members, SHA-256
`35db6b11e9a49209435fab4ec6c0b9d70676010f6209f709695c647b9236c1a1`.
Independently downloaded, CRC/hashes checked. Both build statuses 0; exact
source/overlay/target/stamp verified against section/product ledgers.
Independently re-read all available arm stdout/stderr and count JSON,
checking equality and ordinary ON-repeat equality and dispatch sums.
Deadline 5 check calls, TERM 7 pending-signal events, raw trace 68 trace
path events, nonempty balanced stage enter/exit and equal normalized raw
events. 57 completed arm results before coverage (48 ordinary, 9 semantic);
no complete summary/status ledger, and the baseline coverage failure is
explicit in the actual job log.

| Workload | Dispatch / item | load_global / item | store_global / item | owned-text share + release / item | nonref store / share / release per item |
| --- | ---: | ---: | ---: | ---: | --- |
| byte-at | 25 | 6 | 2 | 4 + 4 | 8 / 7 / 8 |
| byte iteration | 11 | 1 | 1 | 0 + 0 | 3 / 2 / 3 |
| range sum | 11 | 1 | 1 | 0 + 0 | 3 / 3 / 3 |
| comprehension | 10 | 0 | 0 | 0 + 0 | 1 / 1 / 1 |
| concat | 10 | 0 | 0 | 0 + 0 | 1 / 1 / 1 |
| append | 11 | 0 | 0 | 0 + 0 | 1 / 1 / 1 |

Every rate is the measured 4,096 vs 64 count difference divided by 4,032.
Stop-point and worker-stop queries equal dispatch for each workload. One
deadline-check invocation per additional item is common, with no signal/
worker activity in these ordinary runs. No list allocation events grew in
any byte or range case. Comprehension and concat observe 4,095 singleton
reuses at size 4,096 (63 at size 64), two fresh list_new attempts and two
new-list attempts at both sizes, zero COW throughout. Append also has two
fresh list_new attempts, three new-list attempts and one COW at both sizes.
All list cases grow capacity 16 times (6 at size 64). The supposed one
heap allocation per yielded singleton is disproven for these examples.

Byte-at's 25 vs direct iteration's 11 instructions/item and four additional
owned-text share/release pairs are concrete costs of lowering/ownership;
six global loads, indexed null/branch/unwrap and repeated length read are
observed. Direct iteration has the same dispatch density as range-sum,
and per-byte payload allocation is absent for both. These event counts
do NOT measure CPU-site cost, explain the entire historical speed gap or
establish a timing benefit. No promotion, independent timing, or production
source optimization follows from this failed proof alone.
