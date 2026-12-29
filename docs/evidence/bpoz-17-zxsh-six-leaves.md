# BPOZ-17: exact six-leaf AST migration

Candidate `db06fabba03d2838564a1a22e1761e0518896214`, tree `ae4d693f8537ea7487dd7d91dfe88b2bc4b29e24`, direct parent
`40c95ee7a1daa896c2e7dc0764033c5c0a054061`. Source-only proof below.
The six files are unchanged between pre-tranche main `f95f0d40` and
semantic PR #226 head `ac04e996`. Four had drifted since the historical
planner input; this tranche reran the planner, rather than taking those
older branch blobs.

Pinned Zig 0.17.1 x86-64 Linux musl installation payload
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.
The prior read-only AST planner at `0f8b3448`
(`docs/evidence/bpoz-17-zxsh-stdlib-planner/planner.zig.txt`)
SHA-256 `5b84ecf229a2573180371f70eee7acd1c7c86c5db6c23f1cba75913098dbab81`
passed 4/4 tests, three controls and the exact refreshed six-source
authorization corpus. It was authorized by 205 `Z011` diagnostics
from the exact matched parent linter output. Before applying the 200
nonoverlapping edits, each original source blob and original byte
span was checked. No broad formatter or passed-ownership rewrite.

| Leaf | Exact Z011 removals | Parent blob | Candidate blob |
| --- | ---: | --- | --- |
| archive_extract.zig | 51 | `fa6872cfee8e6d9728c37464ba72fadaab5baccd` | `82a0e5c02ecae8010a878f83160fe4fa6d3941fb` |
| host_http.zig | 44 | `39f7e1c667feee444da1bea778225f88c4def44b` | `aba15d2dd6be60ba6fc97b48e911e4795f67df4d` |
| host_process.zig | 29 | `dbe1c6302bcdccd015fc6f2e0910c03384854822` | `f7f36d85b9156aa214ecc32cfcf1306bcbb76e87` |
| linux_storage_candidates.zig | 8 | `5cf230a11248e9f00c2e66ec5eebb9fa504a6f6b` | `ee8d457e680d1aab64bd70fc59908468b54c85d7` |
| loader.zig | 31 | `586cf3fa9800fa39591e379b8624d15df79820b0` | `79ae4df210ce2160b1c47d26fded24dd942b7b16` |
| prepared_cache.zig | 37 | `8d27429c342dbef21dfa8667897df90ff0683fe1` | `9f3ab30b6fde5b0c0e45d39ea5b2d01e0a16c16e` |

Five non-alias sites intentionally left untouched: archive_extract
`fieldNames`/`copyForwards`, host_http `copyForwards`, loader
`resolvePosix`, and prepared_cache `resolve`.

Full-rule app-source lint used the same linter
`a7e8f5b2ad7b8a2374286c96cd8fc5446e776af1319522fe7bcf4a7f06c02ccb`,
same Zig std library and flags:
`NO_COLOR=1 ziglint --zig-lib-path PINNED_ZIG_LIB --verbose src`
from the app. Parent fresh path/line/rule/message multiset exactly
matches the preceding receipt. With line numbers normalized on
both sides, app findings moved **2,366 to 2,166**, exactly 200
Z011 removals and zero new findings. All unrelated findings unchanged.
The two tranches together remove 297 of the original 2,463 across
28 files; the root import-graph gate and catalog are unchanged.
Preserve the existing protected ratchet and its designated reference.

Raw SHA-256:

- exact fresh baseline `1b5380f3e3006f21a52aa34b33448ff5f5204d882441165c2496aee8221fbd05`
- candidate lint `582029483c5ccacaedfe22708ce7516e267a801a084e917c60f1d2b356dc19b6`
- planner and test output `c5f591cb1f34d82006cda93428fd7fb4fb832a3a2d629d4b8f102a5428fb2d9d`
- reconstructed six-file authorization corpus `0a774d5baaef3a6aa85dd116f1e95630f7709eaf672dbc6286484521c3cfe986`

## Native proof status

Pending the serial compiler slot, reserved for the semantic #226
qualification. Planned native x86-64 Linux musl Debug leaf graph
uses the app's real dependencies and existing archive extraction,
HTTP, process, loader and prepared-cache suites, plus an ordinary
temporary-file sysfs/dev-root fixture for candidate ordering and
capacity. No host device or platform privilege operations and no
unverified behavioral qualification claim.
