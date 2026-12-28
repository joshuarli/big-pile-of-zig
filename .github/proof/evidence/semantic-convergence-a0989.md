# Detached ZXSH semantic source convergence

Base: a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35, tree 5a03b1b766cc8b6379b568dc2dea16c69929cd17. All nine shared source/selection blobs were identical to 5ede56077bb4ad90232b7aa54f4775842647c6e4 at the start of this merge. The seven independently pushed source stages are listed below in order; source and fixtures are preserved, not qualified.

| Stage | Exact head | Added selection rows |
|---|---|---:|
| worker temporary paths | 39f138576c433b39c661b5a8d455704ea01c1805 | 1 |
| optional Result contextual constructors | 1b218b95be7ca49a0e9778f1a598960b5863b7b4 | 21 |
| module completion | b6f3eee6910b7eedf6ddba0239bc97f10d5d71d4 | 37 |
| list contextual append and invariant equality | ab31fe39cd452081fe95725c1db42ebd76edba89 | 48 |
| guarded closed callable arguments | 29c400547ab30370d88c2e883963a49bb3184f8c | 38 |
| closed Map/Set module signatures | 5e25bca1a517d418b7fdd574ebea21935a57aac1 | 22 |
| module material aliases and raw projections | cec5f74e4f84c675183715b2f14ac90633600226 | 22 |

All additions use exact already-pushed blobs. 229 unique added paths, no collisions with target or between stages. Source-only merge has one adjacent checker conflict (optional storage expected type and compound append context); both clauses retained, and intermediate checker blob matches the previously audited 37647f4fb076a21e35a856f7bfe204c1a744158e before raw direct field change. Other source changes merged cleanly. No target selection row removed/edited: 6042 -> 6231, 189 unique appended IDs. All nine source/selection combined blobs verified against actual git merge-file or exact append output. No source conflict markers or diff-check whitespace issues.

| Modified file | Exact resulting blob |
|---|---|
| apps/zxsh/parity/selection.tsv | dda943c4dde45453e613f23199017e76a76681c8 |
| apps/zxsh/src/eval.zig | 9c50f2c30abd85c2e84a8d01c01fb0461f4009fe |
| apps/zxsh/src/main_xsht.zig | 31872bbf0f2a80e64d920e79631245cf89aa120b |
| apps/zxsh/src/tests.zig | 814f83c6290fc9ad70eb9a7632fb6dee945555d8 |
| apps/zxsh/src/verify.zig | d6cbf9cf73d14806014a695078ee9562b521ce12 |
| apps/zxsh/src/check.zig | 88543a30367e7452d4c392545e5e2dac5111db75 |
| apps/zxsh/src/lower.zig | df360996f2ba6e674b12914629d37a843d286070 |
| apps/zxsh/src/types.zig | 99fd528cc00b87447a05ac219c09c0f5a43de622 |
| apps/zxsh/src/zxsh.zig | 740dbce79a73c104a94c27b4e5c1922112cb09d5 |

Machine-readable manifest lists each added and changed file by blob SHA (excluding the manifest/this note itself). Source-only qualification remains held: no app compiler, AST, full native replay, timing, CI, canonical pin or promotion. Existing paired baseline receipts compare published b293 and old diagnostic 5ede products; they do not prove the new source. Need exact-source pinned native build, all added pairs, protected/native inventory, verifier mutation tests, OOM/worker cleanup, and required platform gates before landing. The historical 7abd semantic recovery batch is separate (the old rebase plan remains archived); tooling/coverage source branches are not included. The frozen reference target is intentionally unchanged; this is a detached staged candidate.
