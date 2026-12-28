# BPOZ-291 profile comparison: supplied reports only

The implementation compares actual `xsht-profile/1` documents, not native
ZXSH performance estimates. Script profiling, frontend/runtime-stats and
IR tag inventory remain unsupported: their fields depend on the genuine
execution and IR implementations, not on an approximation of Rust's
report. This lane deliberately does not emit invented allocator, hook,
blocked-time or parallel-worker counters.

The two pinned Rust fixture blobs are copied exactly from
`6aa5a740ab1fb218bad6ec161c96edbfda9d99c8`:
`compare-base.json` Git blob `bc347fcfa3a4a45fcfd7e055cbb0328d53939bc6`
and `compare-new.json` Git blob
`f91a7919aacb525ae19d7584a674030af5a20a4f`.
The pinned xsht (SHA-256
`0ff6b21691ebf308fc036db54ca31915f60fc1f3eb64af1935e09b4791c7d5ab`)
actually executed these comparisons:

| Input pair | Threshold | Exit | Outcome | Raw JSON SHA-256 |
| --- | ---: | ---: | --- | --- |
| base/new | 10 | 1 | regressed | `38e633a1813928f3c7936b002a22882ec2ee3b0e49cb675a7c43499d9447f15a` |
| base/base | 10 | 0 | clean | `7a5abadbcdf1bc7884ff936e458a102b72d789ad2f3e8ebba5d547e92666c9fa` |
| base/new | 130 | 0 | clean | `1bc81bfc5e7560685ca022bd78a15c8e83c9c015a8166641b4ca91a0459a79e7` |

All emitted empty stderr, and exact stdout and JSON are preserved in
`oracles/`. The runner compares both output and raw effects. The comparator
orders identity/location groups deterministically, keeps actual supplied
metrics, saturates duplicate arithmetic, and refuses to give conclusive
results when collection metadata, workload status, or unmatched attribution
make a comparison unreliable. It does not rewrite or rerun either report.
Malformed-input diagnostic details, additional control cases and non-integer
threshold serialization still need targeted oracle qualification. Native
zxsht qualification is not claimed by the Rust reference receipt.

## Additional exact controls

The deliberately altered **input fixture** `compare-unqualified.json` is a
qualification control, not a measured candidate. Pinned Rust comparison
returns 3 (inconclusive) even though its matched row has a regression:
workload exit statuses differ, the new profile is incomplete, its
attribution is dropped or unknown, and it has no calibration. Raw JSON
SHA-256 is
`98f504df042f0fbad2693a3a2bd158784b0849cb8e4e7b40089a59fccf614a20`.

Three invalid-input controls all return 2 with empty stdout and no report:
unsupported format, nonexistent input file and negative threshold. Their
actual Rust stderr is preserved in `oracles/`, not inferred from Zig errors.
