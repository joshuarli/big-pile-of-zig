# Second isolated host lint tranche: exact native and lint evidence

Source-only candidate 6e237742 plus a correction to the newly authored
CSV test variable names (avoid shadowing the existing `csv` module).
No production code difference from that candidate. Exact current main
0c0ffc27 retained all 111 prior app Zig files and its build.zig blob,
and all seven changed source blobs were authenticated. The 21 CSV/text
dependency files (4,115,875 bytes) were downloaded from the exact current
main and each Git blob verified; also the embedded Unicode width table
`width.bin` (7272 bytes, blob
`8aa8b49d356aa1f89657bf68daa3da5490cb98f5`) was materialized and verified.
The initial source-only capsule lacked that non-Zig embedded file;
no substitute data was used. The initial AST check caught the
self-authored test shadow, corrected before the final actual run.

Pinned Zig 0.17.1 complete payload SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.
All seven actual source AST checks and pinned fmt checks passed.
Native Linux AMD64 static-musl ReleaseSafe focused tests, actual
existing dependency modules, no fake Unicode data: **10/10** green.

```text
1/10 isolated typed score and native feature bounds...OK
2/10 csv decodes quoted fields and reports the reference's failures...OK
3/10 single null and empty text have distinct CSV and TSV record encodings...OK
4/10 user directory entries follow the XDG file...OK
5/10 project directories use the application name and absolute XDG variables...OK
6/10 project names preserve complete UTF-8 units while filtering Unicode whitespace...OK
7/10 single line sanitization retains whole UTF-8 scalars...OK
8/10 table sanitization retains UTF-8 slices and escapes controls...OK
9/10 utf8Failure matches Rust's Utf8Error positions...OK
10/10 Words splits at Unicode white space...OK
All 10 tests passed.
```

Raw log SHA-256
`e4e983e10124de508bc987d5ade2a7b20baa41b48e9af7a02f8579d5f7d4f168`.
The exact temporary probe source (including the typed Scored and native
features control) is archived next to this file. Command:
`zig test -lc -O ReleaseSafe -target x86_64-linux-musl --test-filter
'csv decodes' --test-filter 'single null' --test-filter 'user directory entries'
--test-filter 'project directories' --test-filter 'project names'
--test-filter 'single line sanitization' --test-filter 'table sanitization'
--test-filter 'utf8Failure' --test-filter 'Words splits'
--test-filter 'isolated typed' --dep csv --dep text
-Mroot=apps/zxsh/src/host_lint_probe.zig
-Mcsv=libs/csv/src/root.zig -Mtext=libs/text/src/root.zig`.

Matched same private source/path/dependency graph, actual pinned
ziglint binary SHA-256
`e78e339e68e398ce6a66841e0636e73072740b35d9e1ef50adf1fef043c67954`,
full rules restricted only to the seven source paths:
baseline 22 findings -> candidate 1, **exact multiset removes 21 and
introduces 0**. Remaining explicit Z011 host_scalar.Words deprecated
utf8Decode (malformed fallback left untouched).
Raw lint baseline SHA-256
`04eb31836f086b2dece7649cfb444e6bc808f4b0557111293590b55bdfe9e70e`;
candidate
`b547f33a9310991ae3a627efa385c68f9b7fb38284dc3fc65213420110c0433c`.
Both exit 1. Exact normalized removed/added/remaining lines and dependency
manifest are archived. This complements the prior measured 96 exact
full-scope reductions; no curated debt catalog transition or final
reference/full application qualification is claimed.
