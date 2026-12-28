# BPOZ-182 — exact stable Zig cross-worktree cache probe

Source: BPOZ `fb9bca395a5b28b263c4e8b0976214c1878f8da9`, actual `tools/docgen` and its local cli/testingx/stdx dependency trees streamed from exact codeload commit. Two independently copied trees had identical recursive file SHA-256 manifest `2f33b7ad6f85648de174664e2222815dc8dc3937a19a3b39a98e693cef3a120a`. Native Linux x86-64, stable 0.17.1 verified complete installed payload `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`, exact repository launcher Git blob `bc758a6e98254a97f0bf2bfa6177c7a3ac09a9ab` through documented candidate-prefix switch. This is a focused package probe, not a bundled toolchain gate or whole ZXSH build. Shared fresh global/local caches, distinct checkout/output paths, `./zig build -j1 -Doptimize=ReleaseFast --summary all --cache-dir <shared> --prefix <worktree>/out`, identical inputs; serial with no other deliberately concurrent local compiles. Shared cloud rather than dedicated quiet host, one sequence; no general speed claim.

| Step | Wall s | User s | Sys s | Compiler step | Artifact SHA-256 prefix |
|---|---:|---:|---:|---|---|
| A1 fresh | 195.603 | 182.316 | 15.638 | compiled 43s, bootstrap included in wall | fa8af9ba |
| A2 unchanged | 3.058 | 0.667 | 2.330 | cached 5ms | fa8af9ba |
| B1 identical source, different path | 36.639 | 34.675 | 3.619 | recompiled 33s | 5c793e30 |
| B2 unchanged | 0.676 | 0.412 | 0.264 | cached 6ms | 5c793e30 |
| A3 return | 0.660 | 0.401 | 0.259 | cached 10ms | fa8af9ba |

Exact artifact hashes: A `fa8af9bafef7af6541aff6e9095f9a21d4e1227f9eca4d58fb9c6df3b237ffee`; B `5c793e30371e237648cdd05db6251152f3f773ff6d7eeb7e8b80082c92152eed`. Same length 5,507,384 bytes. Independent ELF64 section byte hash comparison: 20/22 sections identical, only `.debug_str` and `.debug_line` differ; `.text` and `.rodata` identical. Absolute checkout paths occur in each artifact's strings. Thus this reproduces a path-sensitive miss even on a Zig-only package, not merely C compilation. It does not prove which individual cache key component is causal. The first timing command failed before compiling because `/usr/bin/time` was absent; the recorded sequence used Bash `time`; a later optional `zig objcopy` attempt failed on a read-only default cache, so no stripped-artifact claim. No product changes.

Next: evaluate stable source staging or source-path remapping in a separate, explicitly opt-in development path, retain correct debug provenance and complete gate scope. Do not equate absolute-path-dependent code cache reuse with safe sharing of qualification artifacts. Whole ZXSH, code-change invalidation and repeatable dedicated-host timing still required before BPOZ-182 closure.
