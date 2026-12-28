# Exact full-rule source lint receipt

Source branch `5758e06b82c26420c717f037da9ef811918e92ee` has now been checked with actual pinned
native static x86-64 ziglint, SHA-256
`e78e339e68e398ce6a66841e0636e73072740b35d9e1ef50adf1fef043c67954`,
and verified pinned Zig 0.17.1 std library (compiler installation
payload SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`).

All 111 main Zig source file Git blobs and the package build.zig were
independently matched to a07d7a84's repository tree and the original
baseline capsule. All 19 modified candidate blobs were compared to
the remote staged branch, after replaying the exact line changes in a
private copy. Both complete source-tree invocations used
`NO_COLOR=1 ziglint --zig-lib-path PINNED_ZIG_LIB --verbose src` inside
apps/zxsh. No rule filter, ignores or simple-lint fallback were added.

| Rule | Baseline | Candidate |
| --- | ---: | ---: |
| Z011 | 2243 | 2147 |
| Z036 | 59 | 59 |
| Z039 | 54 | 54 |
| Z037 | 9 | 9 |
| Z012 | 8 | 8 |
| Z013 | 4 | 4 |
| Z016 | 2 | 2 |
| Z026 | 2 | 2 |
| Z030 | 1 | 1 |
| Z009 | 1 | 1 |
| **Total** | **2383** | **2287** |

Exact normalized diagnostic multiset: 96 removals, zero additions, no
other rule changes. The removed lines are archived in
`bpoz-17-zxsh-stdlib-lint-delta.json`. Raw log SHA-256:
baseline `032c7f8277ca90ebd86b1e76945383a0c1c82e8d7553c8296c9f22ffc5d9502b`;
candidate `e3737e4a9386667995810da80bcf38f9b65e20c93f13a82b07a764f0469d52c4`.
Both invocations exit 1, as expected from the remaining 2287 findings.
This precise reduction supersedes the earlier source-only census. It
does not qualify native execution, remove the curated ZXSH debt row,
modify the shared active semantic/proof branches or claim speedup.
