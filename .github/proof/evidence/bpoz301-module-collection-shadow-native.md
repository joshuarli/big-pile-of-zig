# Exact corrected module collection leaf receipt

The corrected detached source was compiled and executed directly on Linux x86-64 with the repository launcher and verified Zig 0.17.1 payload (SHA256 `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`). All six Git blob hashes were independently checked before execution:

| File | Git blob |
|---|---|
| types.zig | `fbbfeb53413f5ca604558eb77dea345f59e4e679` |
| ast.zig | `d02466868c6cd583533455c98a1efe6ecf7434ce` |
| ir.zig | `d9291f818e9e2ae2e08e9eb478828042a70813b0` |
| source.zig | `060555f25856acf3a21b6f0733771bf4fb2c5168` |
| launcher zig | `bc758a6e98254a97f0bf2bfa6177c7a3ac09a9ab` |
| toolchain/SHA256SUMS | `62b8b88311d7c82d1ae56aa4c5dd474def263622` |

Exact command in private tmpfs checkout with private local/global caches:

```sh
./zig test types.zig -O ReleaseSafe -target x86_64-linux-musl \
  --cache-dir "$d/cache" --global-cache-dir "$d/global"
```

Actual output, status 0:

```text
1/2 types.test.interning finds the descriptor a scan would...OK
2/2 types.test.dynamic module collection contracts compare detached invariant shapes...OK
All 2 tests passed.
TYPES_RESULT=0
```

The earlier shadow refusal is gone. This is exact native **leaf** qualification of the type-table regression and corrected source, not a full ZXSH/zxsht build or integrated paired runtime qualification.
