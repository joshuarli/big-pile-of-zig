# BPOZ-314 tee failure diagnostics

This is an instrumented **copy**, not a replacement for the protected
`core/tests/test-uu-tee.xsh::test_uu_tee_linux_only_pipe_error_warn_nopipe_3`.
Do not add timing output to the paired selection or update the ratchet from
these measurements. The numbered input, FIFO reader rendezvous, actual
tee applet and launcher, 10 s command timeout, and final output assertions
are retained. Shell markers only identify the last completed rendezvous
point; they can perturb a timing-sensitive race.

## Repeat

Use an isolated checkout of the compatibility target (record the revision)
and an exact matching candidate and reference tool pair. The test runner
must invoke the real XSH tee script, not another implementation of tee.

1. Run the original test unmodified with `--exact-id`, `--jobs 1`,
   `--events-jsonl`, and `--keep-temp`, using an isolated writable
   TMPDIR and `XSH_PREPARED_CACHE=off`. Retain logs and artifact paths for
   each trial, particularly on failure.
2. For a diagnostic run, copy `tee-phases.xsh` beside the original as
   `core/tests/test-bpoz314-tee-phases.xsh` in the disposable checkout.
   Run `test --jobs 1 --nocapture --keep-temp --events-jsonl events.jsonl
   --exact-id core/tests/test-bpoz314-tee-phases.xsh::test_uu_tee_linux_only_pipe_error_warn_nopipe_3`
   with the matching xsht or zxsht. Use a new event filename each time.
3. Preserve `phase-fifo`, `capture-err`, `capture-out` and
   `tee_file_out_a` under the retained scene. The markers
   `before-reader`, `writer-open`, and `reader-closed` distinguish
   rendezvous from applet execution. On a failure compare the actual output
   against the numbered bytes (decimal 1 through 100000, newline after each,
   588895 bytes, SHA256 below); keep lengths and the first mismatching byte,
   not an unbounded diagnostic dump.
4. Only on an assigned isolated CPU budget repeat the original loaded
   parity-runner experiment (40 parallel trials beside 30 CPU hogs on four
   CPUs, as in ticket #48). Keep the same tool and host pins for each arm.
   Do not increase timeouts or classify failures as passes.

## Current receipt (Linux x86-64, serial, cache off)

Compatibility target `6aa5a740ab1fb218bad6ec161c96edbfda9d99c8`.
The six source files were fetched at that exact revision: root
`xsht-config.ini`, `core/lib/gnu.xsh`, `core/tee.xsh`,
`core/tests/support/uu.xsh`, `core/tests/support/uu-launch.xsh`, and
`core/tests/test-uu-tee.xsh`. Artifact and source identities:

- xsh: `3287e6b162d311e256074773ef5e2ba5c9d9f39dbeb1839d8ee1c9f248583e34`
- xsht: `0ff6b21691ebf308fc036db54ca31915f60fc1f3eb64af1935e09b4791c7d5ab`
- original test: `da54f95de69a9ab0b891d5e32430e205604bf2cf8b8a0dbd1354b2470dd5e5ab`
- probe: `c81abb702dbb922fb6ce8c7daadb86844ff8e108dbcb45ce7dd394e4824d8569`
- numbered bytes: `b2bc7d3f8b652d2ec96865b68ad8f80e22cca174abe1aed7889e242a747d590f`

Each of 9 original and 9 instrumented Rust-reference trials recorded a
schema-1 terminal `passed` event and process exit 0. The first retained
original scene had 588895 output bytes and empty capture-out/capture-err.
The first probe recorded all three rendezvous markers. Across 9 probes,
wall-clock input construction was 114–281 ms, plan setup 0–3 ms,
`process.run` 56–103 ms, and final byte/status check 1–3 ms.
These are diagnostic samples on a shared cloud host, not benchmark data.

The 10 s timeout is on the process plan, not input construction or
post-run verification. Neither a passing test's total wall time above 10 s
nor this small failure-free sample establishes the original race's cause.
There is **no candidate-native receipt** yet: an exact zxsht/zxsh artifact
was unavailable. The protected test and its timeout are unchanged and the
ticket remains open pending the original loaded differential run.
