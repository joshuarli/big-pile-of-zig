# Worker retirement: scoped runtime impact

[Run 52438294511](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52438294511)
passed at exact workflow revision `52704d2d9a08786a1f32890dd9964a781f8c2d85`.
The [raw artifact](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52438294511/artifacts/18109872867)
18109872867 (13,758 bytes) was independently downloaded and authenticated at
SHA-256 `943cb3963a6e91725c273acf9f6cf07a5a02fe585b957fefc2252ce7fe5b2543`.

## Method and boundaries

- Baseline `8dbf435a7395f410bd80535aa3b8144b60ff22da`, tree
  `6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887`, artifact 18027959571,
  ZIP SHA-256 `17ecf9b601db66ce650fc5c03c6a0227ca3723ae9636e4279becabc65e6f1741`.
- Worker retirement candidate `e44735a113c5218fbffae8022410b0568c02ac55`,
  tree `9fd98a52c4017ad2a05aabdf3a65785677573f83`, artifact 18109857255,
  ZIP SHA-256 `9bd294bd4d8094a140fb67dacd94e12149257e2236a3b5286db7b7c6b73153f1`.
- Both are the authenticated x86-64 static-musl ReleaseSafe native-test-enabled
  products, matching reference `b29303014216eda9e3ec3625f37d1b89d9003c34`.
  No rebuild, fallback, interpreter or suite change. ELF and inner artifact
  hashes were checked.
- Native AMD EPYC 7763 on a Microsoft-hosted VM, CPUs 0–3 pinned,
  exact qualification image `oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f`, network disabled during samples.
- The nine fixed cases use unchanged pinned XSH benchmarks (stage/queue,
  stream-stage, checksum, and spawn), and BPOZ parity contracts (parallel
  process capture, file reads/writes, and SQLite workers); source digests
  checked before any sample. Exact planned stdout, empty stderr, exit 0
  required on every call. This is representative scoped evidence, not a full
  fleet consumer gate.
- Twelve process slots, two calls per workload per slot:
  `AA ABBA BAAB AA` (A baseline, B candidate). Fresh equivalent process
  environments, working directories, and homes; includes ordinary startup
  and execution costs, not steady-state-only kernel microbenchmarks.
  Wall time is monotonic time across invocation; CPU is process child
  user+system time from Linux getrusage. Four adjacent A/B slot-median
  ratios; report their median. A/A columns show largest multiplicative
  departure from unity in the two start/end same-product controls.

## Results: all 216/216 exact outputs passed

No missing, unsupported, failed, or timed-out rows; all samples included.
Positive deltas indicate a higher candidate cost (slower).

| Case | Stable exact outcomes | Candidate exact outcomes | Wall A/B median delta | Wall A/A drift | CPU A/B median delta | CPU A/A drift |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stage-100 | 16/16 | 8/8 | +17.95% | 2.01% | +17.20% | 1.74% |
| queue-512 | 16/16 | 8/8 | -1.44% | 1.04% | -1.25% | 1.51% |
| stream-par-8192 | 16/16 | 8/8 | -0.59% | 2.97% | -0.66% | 3.14% |
| stream-serial-8192 | 16/16 | 8/8 | -0.42% | 2.76% | -0.38% | 2.50% |
| worker-process | 16/16 | 8/8 | +0.97% | 7.44% | -0.41% | 6.86% |
| worker-files | 16/16 | 8/8 | +0.21% | 6.15% | +2.77% | 4.50% |
| worker-sqlite | 16/16 | 8/8 | +2.56% | 1.74% | +3.00% | 2.65% |
| serial-spawn | 16/16 | 8/8 | +0.71% | 0.48% | +1.39% | 0.44% |
| serial-checksum | 16/16 | 8/8 | +0.87% | 7.43% | +0.39% | 6.38% |

All individual paired deltas, before any significance interpretation:

| Case | Wall paired deltas | CPU paired deltas |
| --- | --- | --- |
| stage-100 | +17.06%, +19.03%, +16.40%, +18.83% | +15.85%, +18.80%, +15.91%, +18.50% |
| queue-512 | -2.77%, -1.85%, -0.62%, -1.02% | -1.56%, -1.48%, -0.62%, -1.02% |
| stream-par-8192 | -0.28%, -0.91%, -2.79%, +1.84% | -0.38%, -0.94%, -2.86%, +1.81% |
| stream-serial-8192 | +1.40%, -2.24%, +2.40%, -3.53% | +1.50%, -2.26%, +2.33%, -3.40% |
| worker-process | +1.08%, -4.57%, +0.87%, +4.48% | +0.79%, -1.14%, +0.33%, -4.11% |
| worker-files | +1.44%, +2.16%, -2.40%, -1.02% | +3.98%, +4.70%, +1.56%, +0.45% |
| worker-sqlite | +1.84%, +3.29%, +0.47%, +5.35% | +2.37%, +5.27%, +2.82%, +3.17% |
| serial-spawn | +1.14%, +3.81%, +0.28%, -2.33% | +1.67%, +3.79%, +1.11%, -2.12% |
| serial-checksum | +0.99%, +2.05%, +0.76%, -1.81% | +0.75%, +2.38%, +0.02%, -0.88% |

The stage-100 stress case was consistently slower: baseline/candidate wall
median 17.52/20.63 ms, roughly 31 microseconds of additional elapsed time per
one-item stage. Its paired change is +17.95% wall and +17.20% CPU, materially
outside its A/A drift, consistent with the prior tiny-stage stress evidence.
The persistent queue and 8192-item stage do not reproduce this overhead.
The effectful parallel and serial rows show small or mixed changes. SQLite
has a small directionally repeatable increase (+2.56% wall, about 0.15 ms;
+3.00% CPU), while short-effect and checksum measurements have substantial
A/A noise. No representative row other than the deliberately tiny-stage
stress shows a comparable regression. Results are hosted VM observations,
not quiet deployment-host performance qualification.

## Recommendation

Keep the retirement fix's correctness invariant. This result does not
justify returning to the earlier failing lifecycle or weakening thread
reclamation. The extra cost is most apparent when repeatedly constructing
one-item stages, rather than across the batch, persistent queue, parallel
I/O/effect or serial controls. Treat any further worker-reuse optimization
as separate follow-up with exact correctness and independent quiet timing,
not an excuse to postpone remaining #198 qualification. This document
does not authorize reference promotion: protected-outcome, paired native
suite and consumer gates remain required.

The [complete raw sample rows](evidence/worker-impact-52438294511.jsonl)
were recovered from job logs and independently reconstructed byte-for-byte
against the ZIP: 123,150 bytes, SHA-256
`5a6faa1eb1af30d8fe0151c19cff09e21a1d93b025ace2a5d7ecadc23a5f2e29`. All stdout/stderr/expected bytes are Base64 in the
rows. [Artifact member receipt hashes](evidence/worker-impact-52438294511-receipts.json)
allow rechecking the archive while present.
