# BPOZ-182: actual opt-in package cache qualification

Exact staged helper blob `c707ce268a784c17b9f6c96e6ffb3bb4191bf1fd` at `fbb41c1c`. Two isolated checkouts contain the same complete docgen dependency subset from the earlier direct-cache experiment (docgen and its actual cli/stdx/testingx package dependencies; unrelated monorepo directories are empty in this focused fixture). The exact pinned launcher and SHA256SUMS are present; native x86-64 musl Zig 0.17.1, optimized ReleaseFast, serial -j1. The first helper attempt correctly refused a fixture missing the required launcher manifest; supplying its exact file corrected the setup. No modified launcher or fake build.

Each invocation used `python3 -I scripts/zxsh-build-cache.py PRIVATE_SLOT --package tools/docgen --step install --optimize ReleaseFast` with the same private global cache and local slot, from the respective checkout. The global toolchain cache was already warm.

| Arm | Source | Compile | Wall s | Version |
| --- | --- | --- | ---: | --- |
| H1 | A, new slot | 37 s | 41.308 | 0.0.0 |
| H2 | A, unchanged | cached 5 ms | 0.733 | 0.0.0 |
| H3 | B, identical switch | cached 8 ms | 1.083 | 0.0.0 |
| H4 | A, return | cached 7 ms | 0.935 | 0.0.0 |
| H5 | B, edited one version literal | 35 s | 36.625 | 0.0.1 |
| H6 | B, restored literal | 35 s | 36.701 | 0.0.0 |

The identical A/B outputs and restored source produce exact SHA-256 `d3a03ac473c84c70b98dfe2c7a248a0e1c5bb45d5249f64f14c9088f161b0c82`; edited version `377af923f37cb70e9f2376f6186d4fefbe977a4b59dcdd2c1f9ccdbe1649b887`. Each binary was actually run to verify `--version`. Compare the earlier direct same-source cross-checkout 36.639 s rebuild and stable-path experiment (0.945 s). The real helper preserves cache reuse on identical switches and correctly rebuilds edited/restored content. It is not a multiversion cache and no default or qualification path changes. This is focused actual docgen evidence; full native monorepo qualification and self-hosted backend/incremental evaluation remain outstanding.
