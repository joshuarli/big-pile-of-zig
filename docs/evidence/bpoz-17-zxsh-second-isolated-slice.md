# BPOZ-17: second isolated ZXSH lint slice

Exact current main `0c0ffc27324aa0c93fc170335646b64cdd4d8862`; all seven modified source blobs
matched the previous full-lint capsule and active proof source. The
semantic and tooling owners confirmed no active source overlap.

- host_csv uses exact pinned allocator print/find alias names; the two
  mixed boolean expressions make the existing intended branch grouping
  explicit. New controls distinguish one null/empty CSV cell, TSV null
  and explicitly refused TSV empty cell.
- host_cpu explicitly groups each shift in the existing AVX512 mask.
- host_user_dirs, host_tui and table use the pinned Utf8Iterator
  nextCodepoint API, whose implementation invokes the same
  nextCodepointSlice and utf8Decode with the same unreachable policy.
  Save the prior byte offset and use the iterator's post-read offset to
  retain the exact original UTF-8 slice; no re-encoding, malformed-input
  policy or whitespace/bidi/control behavior changes. Three added
  controls cover multibyte names/sanitization and invalid table text.
- host_scalar migrates its two fixed-buffer print aliases, leaving the
  existing malformed-input fallback in Words unchanged.
- close_matches makes Scored nameable in its internal module because the
  public Matcher.best signature already returns it; no root export,
  allocation, layout or matching behavior change.

This is a source-only candidate, expected to remove 16 Z011, four Z039
and one Z012 diagnostics. Exact pinned lint and native focused tests
pending; no entire ZXSH debt closure or catalog exemption. Keep shared
semantic evaluator/checker/CLI/parser/tooling and regex malformed-input
paths untouched until their owners finish. The prior independent 96
diagnostic reduction remains separately staged and actually measured.
