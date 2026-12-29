# Child source receipt: executable producer slice

This candidate implements the first standalone child coverage route. A
`zxsh` run with the existing `XSH_COVERAGE_TRACE_DIR` environment variable
uses a fresh, optional source-observation preparation instead of reusing a
prepared cache image. Without coverage, the normal run path, cache,
environment and dispatch remain unchanged. The reserved variable is not
present in the ordinary script's environment map.

The admitted slice is one readable source, branch-free statements and
procedures, without dynamic or nested child images. It requires a known
source observation for every admitted executable statement; unused/unlowered
or otherwise ambiguous bodies remain explicit refusals. The final script
value is an actual source site, not inferred from the final status. Coverage
counts are actual dispatch counts on the observed PCs; source statements
with the same origin aggregate those counts. Real procedure definition hits
are emitted without invented call-site or lifecycle events.

Receipts use the existing child JSONL format with an optional native
`source_digest` extension that binds observations to source bytes. The
whole bounded document is validated before exclusive publication. The
standalone Rust-wire decoder still accepts the original pinned Rust rows
without that extension; a future native parent must require and compare the
native digest against the source it actually inventories.

Use `fixtures/child.xsh` as `child.xsh`, from a fresh working directory,
with `XSH_COVERAGE_TRACE_DIR` pointing to a fresh trace directory. The
pinned Rust reference already ran that exact source (raw receipt in
`../child-wire-rust-oracle.jsonl`). The native producer must return status 0
and preserve ordinary stdout/stderr while emitting real count-one statement
observations on lines 1 and 2 and the entered definition on line 1. Its
native projection intentionally does not fabricate the Rust call-site and
exit lifecycle events. A source with a branch or an incomplete plan must
refuse rather than publish unobserved hits.

The persistent child `fixtures/tests/child-coverage.xsh` is the next
supervisor fixture, not yet a matched selection. Parent propagation must
use an owned per-test receipt directory, preserve original process lifetime
and diagnostics, and ingest only authenticated stable source identities
before temporary cleanup. Current parent coverage admission still refuses
child execution. This source-stage producer is not yet a native
qualification or end-to-end child coverage claim.

## Persistent direct child reference

Pinned Rust `6aa5a740` actually ran the supplied
`fixtures/tests/child-coverage.xsh` plus `fixtures/child.xsh` with
`xsht test --cov --cov-json report.json --jobs 1 tests/child-coverage.xsh`.
Status 0, one complete test trace, two observed files, 4/4 source lines,
and 2/2 procedure entries. Exact report SHA-256
`0192f91f0f7143df6c20fd316fdfe27ffb9cedc221affc024286e30b65f98598`.
The direct child is part of the same test's line associations and the
report still says `unobserved_children_possible: true`. Preserve the
actual report's line denominator and source ownership when implementing
parent receipt ingestion. The child runtime stage remains unqualified.
