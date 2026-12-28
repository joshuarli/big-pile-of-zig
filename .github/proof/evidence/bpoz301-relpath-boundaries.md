# BPOZ-301: validated path representations at existing Path boundaries

Detached source candidate based on `5f1dc3f2dfb93dfc7d9f71d324a0c5c5452d12c7`, tree `d2bd14f129c92ef3a55f9ef8dcbd963cb492e831`. This is not promoted or full native-qualified. Existing reference refresh and graph runs are unchanged.

## Actual diagnosis

The untouched pinned `b29303014216eda9e3ec3625f37d1b89d9003c34` Rust test file `tests/xsh/stdlib/rel_path.xsh` (blob `ec9d8092b8a22fe4d1cf163d6cc9d476bf0741e6`, SHA-256 `5c89d4b863124993deb71263fac8a4f67ce0002b12a05d0f451c19d745478406`) checks successfully against published Rust xsht. Exact prepatch ZXSH `8dbf435a7395f410bd80535aa3b8144b60ff22da` fails checking four related boundaries: RelPath.ext and with_ext, RelPath SortKey, List[RelPath] entering a disjoint union of Str and List[Path]. The four-control variant makes the existing Path representation explicit immediately before each site. Rust checks it; ZXSH then reaches a fifth independent verifier refusal, function 10 instruction 81 bad path operation. Replacing only the existing runtime-guarded RelPath receiver with its checked require yields a fifth control that checks on both products. Control source and raw base64 stdout/stderr/status are attached in the adjacent JSON, along with all exact direct scripts and product hashes. 186 actual direct observations across 79 saved cases; six additional whole-file check observations. Neither reference result is a post-fix runtime receipt.

## Candidate

* `check.zig` resolves only the existing Path ABI methods ext/ext_or/components/with_ext on a RelPath receiver. with_ext remains Path-returning; invalid extension/fault semantics stay in the existing runtime.
* `types.zig` admits RelPath as an existing lexical Path SortKey (including recursively closed record keys). An assignment may forget a validated base representation and then inject into a disjoint union member; it does not change View.within, membership/narrowing, inverse validation, general collection covariance, or optional-source union assignment. The prior separate shadow correction (field capture versus Table.field method) is present exactly once.
* `lower.zig` materializes narrowed Path names and record fields using existing authenticated requireSchema/any_require, preserving source span and mode. It does not change verifier assumptions, unchecked casts, runtime path validation, index or map-lvalue narrowing rules.
* Add 53 immutable paired scripts, 67 selection IDs including 14 forced-frame controls, no old removals. Include negative validation reversals, direct membership refusal, optional sort refusal, exact integer list invariance, path-returning invalid extension, sorting and mutation snapshot controls. Previously published original source is not edited.

Known out-of-scope diagnostics: chained optional Path/RelPath extension methods, direct optional Path type tests without nonnull guard, nonstable index/Map narrowing, existing extra note differences in some RelPath assignment errors, and original Rust compact-indexed-build refusal for selected forms of union/optional narrowing. Their direct observations are retained, not admitted to the paired selection as pass claims. Do not count the whole original RelPath file's 16 rows recovered until exact candidate execution.

## Focused native receipt

Exact pinned Zig payload 0.17.1 x86_64-unknown-linux-musl SHA-256 `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`. This exact candidate types blob `5bf3ed36de95a62b7edb40b42f40af37c2ac315e` tested with launcher blob `bc758a6e98254a97f0bf2bfa6177c7a3ac09a9ab`, locked SHA256SUMS blob `62b8b88311d7c82d1ae56aa4c5dd474def263622`, ast/ir/source dependency blobs `d02466868c6cd583533455c98a1efe6ecf7434ce`/`d9291f818e9e2ae2e08e9eb478828042a70813b0`/`060555f25856acf3a21b6f0733771bf4fb2c5168`. Ran `./zig test types.zig -O ReleaseSafe -target x86_64-linux-musl --cache-dir <isolated> --global-cache-dir <isolated>`. Actual exit 0:

```
1/3 types.test.interning finds the descriptor a scan would...OK
2/3 types.test.dynamic module collection contracts compare detached invariant shapes...OK
3/3 types.test.validated base representations enter unions without narrowing authority...OK
All 3 tests passed.
```

This verifies only the leaf type implementation and its bounded controls. New checker/lower graph compilation, full paired parity (including original unaffected file), native protected partition/ratchet and platform performance qualification remain pending. Do not use this receipt as release evidence.
