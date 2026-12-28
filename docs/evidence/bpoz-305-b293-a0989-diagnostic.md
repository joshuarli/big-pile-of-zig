# BPOZ-305: matched source-native diagnostic workloads

**Exploratory evidence, not product qualification or a promotion decision.**
The source-native reference and candidate came from their exact first proof
artifacts; the final reproducibility/independent native proof is separately
held. Both products ran the same generated input and pinned script per case.

## Exact provenance and method

- Rust XSH reference `b29303014216eda9e3ec3625f37d1b89d9003c34`, native
  x86_64-unknown-linux-musl verification profile, static PIE, artifact
  `17962940897` (48,601,123 bytes; ZIP SHA-256
  `5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5`),
  executable SHA-256
  `f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc`.
- ZXSH `a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35`, tree
  `5a03b1b766cc8b6379b568dc2dea16c69929cd17`, x86_64-linux-musl
  ReleaseSafe with native-tests enabled, static, artifact `18023654482`
  (53,567,789 bytes; ZIP SHA-256
  `18d759c712768ddff818d679f9ef0a9ef91f7e6b6b54ee53f8013d1d3b8b784d`),
  executable SHA-256
  `41452d06980d2e1605d618783c1799c508db046ade0f26aab9d3cea62b8ddd38`.
  The candidate's receipt and archive ledger bind the same reference ZIP.
  These are source-native diagnostic profiles, not a comparison of the
  separately published shipping binary or future optimized ZXSH release.
- Historical fixture closure: exact tracked XSH `6aa5a740ab1fb218bad6ec161c96edbfda9d99c8`
  blobs core/cut.xsh `3f7cf0f4bc99f5729e43a0902db8708e32af8fcf`,
  core/lib/gnu.xsh `65eeaffeaef3af51cfc8f4b1060facf4fb86bb99`,
  core/lib/text_a2.xsh `515d280ebcdd37d0a43893cbc55e44c333a9cbbb`.
  These are not b293's changed core files. The synthetic byte-loop/list
  fixtures are generated exactly by the saved harness (262143 list items,
  262144-byte lines), not a claim to recover the previous historical line.
- Native Linux x86-64 host, Intel Xeon Platinum 8573C, pinned CPU 8; load
  average 0.183/0.299/0.369 before and 1.010/0.638/0.493 after. Exclusive
  local timing slot, not an independently dedicated benchmark host.
- 20 untimed exact smoke observations, then 102 timed/profile observations:
  48 AB/BA processes, 24 AA, 24 BB, six separate candidate phase profiles.
  Four balanced randomly ordered AB/BA pairs per case, two same-arm
  control pairs per case/arm; seed 30520261228. Prepared cache disabled.
  All exit statuses, bytes, and bounded side-effect checks matched the
  specified outputs. CPU is actual child user+system CPU from wait4; raw
  observations also record wall, RSS and launcher RSS floor; no RSS claim.

See `bpoz-305-b293-a0989-diagnostic.json` for normalized exact observations,
inputs, artifact and phase receipts, raw artifact SHA-256 and order.
Transient paths are normalized and the container nodename omitted, never
timing/status/digest/counter values. The exact scratch harness is preserved
as `bpoz-305-matched-probe.txt` (not a production tool or CI dependency),
SHA-256 `08ee78e9450100f52ddd598ef8b1772b27b22237e2ccf58b4c51f59eb08ff5c5`.
For replay, copy it to an isolated Python script beside a `cut-manifest.json`
containing the above path/blob pairs and exact cut source closure. The probe
verifies those blob IDs and both product receipts/binaries before measuring.

## Result

| Case | Rust median CPU (ms) | ZXSH median CPU (ms) | Paired median ratio (min–max) | Max AA / BB noise | ZXSH profiled eval share |
| --- | ---: | ---: | --- | --- | ---: |
| comprehension | 186.6 | 415.4 | 2.196 (1.590–2.273) | 1.026 / 1.337 | 99.3% |
| concat | 225.1 | 456.9 | 2.119 (1.846–2.193) | 1.067 / 1.266 | 99.7% |
| cut-field UTF-8 | 2089.7 | 3608.3 | 1.759 (1.633–1.955) | 1.098 / 1.043 | 99.5% |
| cut-char | 3300.7 | 6620.1 | 2.021 (1.943–2.103) | 1.024 / 1.047 | 99.8% |
| byte-at-sum | 175.0 | 1050.6 | 5.989 (5.957–6.940) | 1.032 / 1.108 | 99.9% |
| byte-iter-sum | 84.6 | 465.1 | 5.395 (5.212–5.865) | 1.542 / 1.066 | 99.7% |

All minimum ratios exceed the maximum measured same-arm noise for that case.
The byte-iteration/reference and comprehension/candidate controls are
particularly noisy, so retain the ranges. This is strong exploratory evidence
of a current execution deficit, not a statistically independent host
qualification. Do not compare the ratios directly to the older issue's
different reference, host, cut fixture and measurement conditions.

## Source attribution and next intervention

The separate candidate phase profiles attribute 99.3–99.9% of CPU to eval,
not discovery, parse, check, lower or verification. This does **not** identify
a CPU site within the evaluator.

Exact candidate lower.zig blob `65212b11f63c165c96d4bf8209ec7c1148a84a62`
shows collect creates an empty list (7343), and its ordinary yielded item
is lowered to singleton list_new then list_extend (4295–4296). Range
comprehension also preserves per-item stop behavior (4108). Eval blob
`52217b7601a38eb3019f33b639be5fb0b649403d` has newList allocating a list
object and backing capacity (4885), but **list_new already has a reuse fast
path for an existing uniquely held singleton destination** (29975). So a
singleton allocation per item is a hypothesis, not an observed fact.
The scope/temporary lifetime determines which path actually executes.
list_extend (30150) transfers ownership outward and extends the destination;
extend (8196) copies a shared destination and grows capacity as necessary.
bytes.concat itself lowers to list_join (6307–6311), which allocates a temporary
array of slices before joining (29519). Separate sample medians for concat
minus comprehension are approximately 41.5 ms on ZXSH and 38.5 ms on Rust,
overlapping workload-specific noise. There is no evidence to make list_join
the first optimization.

The byte-range loop emits bytes_get (4131); the index-based method and
direct iteration converge on the interpreter, but bytes_get (28033) calls
store (4556) while str_byte_at (28049) makes a nullable Int directly.
Both loops are 5–6x slower despite this difference, suggesting common dispatch,
instruction count, or ownership/check overhead rather than a single bounds
check. The interpreter preamble (27535–27568) enforces stop points, worker
cancellation, deadlines, coverage and trace. Do not shorten signal, timeout,
trace, coverage or cleanup semantics for a microbenchmark.

Proposed next coordinated intervention, after the semantic owner has merged
and frozen the next exact lower/eval source:

1. Build a counter-only diagnostic arm sharing the exact source, with optional
   per-op counts and explicit list_new singleton-reuse vs fresh allocation,
   newList requested slots, extend capacity growth/COW, and store/share/release
   counts by primitive versus reference-bearing tag. Count stop/checkpoint
   paths and actual instructions; do not use a timer on every opcode.
   Check ordinary versus counted exact outputs/faults; count controls include
   empty, singleton, splice, aliased and nested lists, and direct/indexed bytes.
2. If singleton allocation is material in the actual comprehension, fuse the
   singleton/list_extend path into a verified single-element append preserving
   outward transfer, COW, reference lifetime, element conversion, OOM and
   error-order semantics. If reuse already dominates, do not represent the
   intervention as allocation elimination; only pursue it if dispatch/refcount
   evidence supports the benefit.
3. Independently compare opcode/checkpoint density of the byte loops against
   an incumbent with identical behavior. Any dispatch or primitive-slot
   specialization must preserve the exact logical checkpoints, tracing,
   deadlines, worker cancellation and error ordering. Differential interruption
   and worker/trace controls are mandatory before any performance qualification.
4. Re-run matched pairs with the next exact qualified source-native product,
   independent quiet/native host evidence and a separate current-b293 core
   cut closure case. Do not silently replace the historical fixture.

No evaluator, lowerer, verifier or language source has been changed by this
diagnostic lane. BPOZ-305 stays open.
