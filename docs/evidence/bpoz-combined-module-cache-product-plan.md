# Combined module/cache product comparison plan

Status: predeclared comparison; **not executed**. This does not authorize
another build, release or change to the native ratchet.

Inputs:
- Exact combined source/revision/tree to be supplied at integration; use
  one already-built exact shipping candidate archive, not a separate
  candidate/toolchain build. Admit three ELF product digests, source-bound
  manifest and pinned Linux static-musl x86-64 profile.
- Exact b29303014216eda9e3ec3625f37d1b89d9003c34 Rust XSH/XSHT/helper
  reference bundle. Verify the actual archives and digests, not an
  executable on PATH or a hand-authored fixture substitution.
- Native fixture already used in qualification
  `oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f`.

## Reconciliation before product build

Exact source d507673f3c3f4ca64fccfc50a9539283544c62c4 qualifies seven named
native unit controls plus two harness imports, 9/9 actual tests
(d258c489a77afdb17e120c9087ed812db4ea784f); raw workflow remains red due to
an aggregate predicate error, not a compile or test error. Exact W9
successor 00062af01c1f857e81ee9cd81bc32cf42c31c9a2, tree
63add3bcc2717206ec4be7a777b58999713f79bb, is the independently reviewed
f70a3e8 base plus the early path/source/statement length gate in leafKey
before any quadratic duplicate scan (shared with Key.init), and a
33-literal repeat control requiring unchanged IR and trace bytes. Exact
successor source blobs read back: check f1c479f563164319cc90019effb2ed6917f3fd49,
checked_leaf_cache ba88265515521bdcc7a524c42488193dcb413575,
eval 20a6061308d2d45afb1e2ee9ef68024220c9bab0,
zxsh dbd8aa831772af49efa02308853db3c367cdf028; prepared_cache remains
965f099341397dc8121586befde34646fdff77a6 from d507. The source review
found narrow absolute real-file identity, nonallocating persistent/receipt
intent guard, all five scalar class controls including private/public
bindings and bounds, duplicate/reserved/negative-zero fallback, exact
scope guards, trace path preflight and fresh closure ownership. Standalone
Cache controls 3/3 passed per its review receipt; integrated checker/eval
unit and actual product controls remain pending. Do not interpret this
source review as full W9 or release qualification.

Against base600, acf287828320630b8c121a94069d80538362580b changes nine files:
loader.zig, main_xsht.zig, prepared_cache.zig, stdlib/git.xsh,
stdlib/redact.xsh, xsht_discovery.zig, xsht_module_graph.zig,
xsht_reference.zig, and tests/gates/zxsh-module-graph/module-graph.xsh.
Only overlap with d507 is one prepared_cache manifest line. Preserve
`canonical = import.canonical orelse file.absolute` in describe: acf
loader uses an embedded logical library identity and real canonical
physical-copy identity. Using file.absolute alone for the latter would
make its cache manifest unverifiable. Keep the other eight module-graph
files as one coherent change. W9 must reject synthetic library identities
from its User-role scalar cache. Prove the actual merged source and
combined product; acf's prior repomod gate and held experimental release
cannot substitute for new product qualification.

## Original native case inventory and observer distinction

Use unchanged b293 test source, verify Git blob IDs:
- tests/xsh/module-load-prepared-cache.xsh —
  db747d19aacf3b9c8a7fda589f367399436bfc33
- tests/xsh/stdlib/module.xsh —
  d373468b86eba8c44607e1a48b58625c82ab90ce

All seven IDs expected passed by pinned Rust. For candidate, required
outcomes after combined source integration:

| Exact case suffix | Prior protected / known gap | Required |
| --- | --- | --- |
| test_module_load_reuses_a_cached_module_program | unprotected; final600 differ | pass |
| test_module_load_build_failures_stay_catchable_with_a_warm_cache | unprotected; final600 differ | pass |
| test_loaded_module_declarations_still_run_as_native_tests | protected pass | pass |
| test_stream_producer_delegates_to_a_loaded_module_export | prior unsupported | measure exact outcome |
| test_private_error_families_do_not_enter_the_importer_namespace | prior unsupported | measure exact outcome |
| test_a_contract_family_does_not_meet_a_loaded_module_family_of_the_same_name | prior unsupported | measure exact outcome |
| stdlib/module.xsh::test_module_load_reuses_checked_imports | unprotected; final600 differ | pass |

First six case IDs prefix `tests/xsh/module-load-prepared-cache.xsh::`;
last prefix `tests/xsh/stdlib/module.xsh::`. In a942680's raw final600
both independent disk cases executed but had stored.len 0 versus1.
W9's actual child printed accepted values but trace.tsv was missing.
Do not classify any other gap as repaired merely because of these
implementations, and do not accept absent, skipped, missing or silently
reclassified required cases.

The two original disk cases call run_loader -> test.run_script; exact600
eval.testScript (33381–33526) launches the process directly, records
source/status/stderr and detects a nested refusal from stderr, but does
not call runObservation or inject a preparation observation FD. Hence
their prior status0 and true zero stored-image failures. W9 uses
test.expect, which is the same testScript path. Tests using run.capture
instead go through eval.runProcess (34117,34187) and runObservation
(34569–34593) when host.records exists, with child propagation as
applicable. d507 retains the old explicit absolute XSH_PREPARED_CACHE
+ preparation-observation refusal in zxsh.runScript (736–742), and its
persistent module route separately excludes observed invocations.
The three prior run.capture cases may encounter this or language
limitations. Do not change the observation path to make them pass,
or weaken unrelated unsupported-refusal classification, unless later
actual raw evidence and supported semantics establish an independent fix.
No fixture TMPDIR changes: existing scripts/zxsh-parity.py creates
absolute run root and TMPDIR as documented in bpoz302-xsht-temp-root-parity.md.

## Exact actual runs

Reuse existing pinned fixture driver, including TargetTree.native_files
to stage original source and fixtures, new_native_run_dir to retain the
normal absolute run root, native_tools to install authenticated candidate
and reference tools, and witness_file_verdicts for one exact test ID per
call. The helper already executes candidate
`zxsht test --keep-temp --stop-on-unsupported --events-jsonl ... --exact-id ID`
and actual reference xsht, compares native_file_verdicts plus recorded
reference outcome. Use existing witness fixture rules; no newly required
fixture environment variables or fake PATH tools. Choose one case at a
time so an unsupported case cannot hide a later test. Preserve the base
and its candidate/reference raw events, stdout/stderr, status, test roots,
nested invocation records, staged source blobs and refusal reasons,
rather than the usual witness_report discard(base). Wrap the existing
observe_tool call in a read-only recording callback to serialize its actual
Observation return (raw byte streams, status/termination, runner PID,
problems) before returning it unchanged to witness_file_verdicts; do not
alter commands, environment, budget, or native verdict logic. Capture reference
temporary evidence in a bounded independent control only if needed; do
not weaken native qualification or modify its environment. Confirm exact
case ID set (7 unique rows) and nonzero or missed-result accounting.

Retain real cache evidence:
- Two unchanged tests assert actual stdout/stderr/status and cold image
  count1; warm path/inode/mtime remains exactly the same; rejected build
  never rewrites the original entry. Capture actual retained
  .module.xshprep path/inode/mtime/SHA256/size and verify regular private
  image; no fake image or trace. The exact tested source already proved
  the compiler callback count stays1 across cold/warm and malformed
  cache refusal; new product replay must establish actual file and
  behavior, not infer it from unit count.
- W9 required original test: 5 returned values exactly 42, one
  `checked` and four actual `check_hit` records for shared.xsh.
  Capture raw trace TSV with genuine checker event source, owner,
  sequence, source key/domain; distinguish from on-disk prepared image
  hits. No reuse of initialized values or fake trace.
- Within the same combined artifact and same native fixture, use bounded
  direct fixture-derived controls already captured in the source audit:
  process off and scoped absolute -> no image; process absolute and
  scoped off -> exactly one module image; changed imported constant ->
  new image and correct value, prior entry preserved; warm rejected
  module -> same catchable output, status and old image; stale/corrupt
  image -> no unchecked reuse, fresh verified repair; preserved old
  script-cache and actual same-byte redirected embedded-copy alias
  invalidation under acf manifest semantics. Compare to exact pinned
  reference, preserve raw pre/post image identities and digests. Do not
  count an initialization snapshot or claim time gains.

Acceptance remains source-bound for this exact product. The six-case
file's prior unsupported results stay honest, and only actual success
can expand the ratchet after normal policy approval. Follow with exact
module-graph/Buildlib/semantic/native and release reliability gates as
authorized, not another uncontrolled full matrix or timing rerun.
No performance result, platform expansion or canonical release claimed
by this plan.
