# Isolated #212 delivery proof plan

This is intentionally dormant, source-qualified only. Exact candidate
`4364e55286926737a588924c3dcd730add89d0f5` tree `75717799e4ce89bf2067c81cd5caf162e534336a`, on main
`a1ef53b42c587501eae3e49b3c5339f82864cd2c` tree
`31a4840528a7f234381ac04dc998ff2ced633a99`. Initial source
`a31ca75c704ba27ea425cf7ff8f989376296a27a`, followed only by two
Zig 0.17.1 formatter-proven test-helper whitespace changes. The original
`#212` draft `505f730157392309d3c95b56e0afed9a686086a1` is unchanged.
Original and recovered runtime +/- lines are identical in cli, eval and
parser; the test helper uses the equivalent pinned allocator print API.
All 14 hunks in recovered `0532fec707b78e36c2525b60ec7fd415f1f92dec`
had unique identical preimages in current main. Follow-up source-bound
evidence was recorded at `a70a20103db47ff3bf972be5dff8aad0aa10c352`.
Only the four exact fixtures, four code/test source files and 12 added
selection rows are present (all 6,042 original selection rows are an
unaltered prefix). No #226, production pin, policy, ratchet or owner
decision changes.

## Phase 1: one graph product and bounded focused admission

Activate only the reviewed driver at `proof/zxsh-b293-recovered-212-focus`.
Reuse the exact already-qualified prepare driver and pinned b293 Rust
reference archive #17962940897, immutable fixture and source checks.
One actual native-tests-enabled x86_64-linux-musl ReleaseSafe product
trio, exact source revision, tree, byte digests, static ELF, clean
checkout. Upload before focus, retain raw failure. Do not rebuild on
focus refusal.

- Original 12 exact paired IDs: 2 process/parser, 10 CLI alias, help,
  fallthrough, empty/subcommand controls.
- Seven additional source-bound direct witnesses (not changes to
  canonical parity selection). Each was executed twice with the actual
  pinned Rust xsh SHA `f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc`.
  Exact termination, stdout, stderr (only fixture/exe path masking),
  no file effects, real process/session cleanup required. Direct
  checks exercise wait/spawn/run/worker copy identity, ordered pipeline
  status, same vs different failed executable paths, actual 0700
  invalid executable, nonexecutable and missing target diagnostics,
  typed List[Str] splice and bytes/stream question boundaries.
- Scoped unchanged native files (170 IDs, 145 protected including all
  original 28 lint-command tests):
  - `tests/xsh/run.xsh`: 69 recorded IDs, 68 protected.
  - `tests/xsh/run-argv.xsh`: 10 recorded IDs, 0 protected.
  - `tests/xsh/signature-cli-metadata.xsh`: 8 recorded IDs, 8 protected.
  - `tests/xsh/signature-cli-subcommands.xsh`: 10 recorded IDs, 10 protected.
  - `tests/xsh/signature-cli.xsh`: 18 recorded IDs, 12 protected.
  - `tests/xsh/process-byte-cli.xsh`: 4 recorded IDs, 2 protected.
  - `tests/xsh/checker-commands.xsh`: 9 recorded IDs, 8 protected.
  - `tests/xsh/mock-workers.xsh`: 7 recorded IDs, 2 protected.
  - `tests/xsh/command-operation-boundaries.xsh`: 2 recorded IDs, 2 protected.
  - `tests/xsh/constant-resolution.xsh`: 5 recorded IDs, 5 protected.
  - `tests/xsh/lint-commands.xsh`: 28 recorded, 28 protected.
  Actual native scope receipt must hold the original ratchet; no
  mismatch, missing case, spurious diagnostic, rejection or new
  environment exception. Known unprotected unsupported outcomes are
  not counted as passes.
- Existing `test-focused -Dtest-filter='cli '` native Zig unit-only
  compile/run on same prepared graph/cache, exact source flags and verbose actual compiler argv with exactly one `cli `
  filter. Require matching nonempty real build count, then replay only
  that emitted test binary at the same cache path and seed, without
  compilation. Map every actual named and anonymous outcome to an
  exact tracked or authenticated pinned-library source declaration;
  require all selected test-root declarations and all three recovered
  CLI tests, record legitimate imported names separately, and require
  zero fails/skips. Product trio hashed before/after. This unit binary
  may compile once; there is no second product graph build command.
- Preserve raw paired/native receipts, diagnostics, process effects,
  unit output, and all failures. Exact artifact admission and
  independent readback precede any next phase.

## Phase 2: immutable product-only dual full qualification (held)

After first exact focus success and independent artifact SHA readback,
rebind the existing `e837efd67495b41efd9a959725db3af5b990e16c` artifact
qualification driver/workflow and strict agreement script:
`.github/proof/zxsh-candidate.sh` (blob 0b803b33d3e70763778da161ec9311d40d9386e2),
`.github/proof/zxsh-candidate-agreement.py` (78772cbaa92f2bde9694acd335a0bb770b18fc53),
`.github/workflows/zxsh-combined-qualify.yml` (be818fe8cc7cf8c54856c205f0bad4f399b6e5c9).
Replace only the candidate revision/tree and exact newly published
producer artifact ID/ZIP/member SHA/bytes, and selection denominator
6,530→6,054; source-build graph must not run again. Two independent
fixture runners restore the same qualified trio, using existing two
pinned Rust oracle archives and original gate scripts. Full native
denominator is exactly 18,939 in both maps, 17,774 protected outcomes,
all old 16,797 and reviewed 11 retirements unchanged. Preserve every
recorded gap/status transition, no new gap IDs, no newly changed
nonpassing status, no protected loss, duplicate/missing IDs, missing
receipts, owner exception, or presumed pass. Frontier 1,338 files,
full paired 6,054 and sweep/control, archive/endings and ordinary Zig
unit gates, original pinned Buildlib+Repomod consumers in original
scope. Actual artifact-bound native/sweep/consumer execution stays
read-only; unchanged archive/endings unit graph may compile its
separate test binaries but must not substitute the admitted trio.
No proof publication or main merge merely for focused success. No
auto-retry or change to comparator/fixture policy.

This is a separate smaller delivery candidate, not a replacement for
#226. If actually merged with strict proof and ordinary CI, reconcile
the complete #226 source against current main: same four source
files and four fixtures plus the 12 selection rows are already
present, preserve original source additions once, rebase exact
622-path campaign and avoid duplicate test IDs.
