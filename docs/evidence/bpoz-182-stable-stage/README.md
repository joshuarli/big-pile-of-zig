# BPOZ-182: persistent staging follow-up (2026-12-28 UTC)

The preceding [direct-path experiment](../bpoz-182-cross-worktree.md) showed 36.639 s first compile in identical path B despite warm shared caches (A return 0.660 s). This follow-up used the same native x86-64 musl Zig 0.17.1, source manifests and ReleaseFast docgen target, serial `-j1`, with a fresh private global/local cache. The stable staging directory had `tools` and `libs` symlinks into one complete checkout; its path and build arguments did not change when switching to the identical checkout.

| Arm | Source | Compile | Wall s |
| --- | --- | --- | ---: |
| S1 | A, cold | 37 s | 211.601 |
| S2 | A, unchanged | cached 11 ms | 2.682 |
| S3 | B, byte-identical switched tree | cached 12 ms | 0.945 |
| S4 | B, unchanged | cached 10 ms | 0.875 |
| S5 | A, switch back | cached 8 ms | 1.173 |
| S6 | C, one changed version literal | 34 s, version 0.0.1 | 35.385 |
| S7 | A, revert | 31 s, version 0.0.0 | 32.460 |

S1–S5 and S7 have identical binary SHA-256 `300ea18d823db514669f8bf98f639bc28ad17f24c76027c6fbeeb1644978b015`. S6 has distinct hash and actual version output. Switching C initially failed to configure because its separate tools subtree lacked the sibling libs path; that failure is retained, then corrected by adding the unchanged libs symlink. The prior direct A/B outputs differ only in debug sections; the staged source outputs are byte-identical across identical source switches. This establishes real cache reuse and correct modified-input invalidation for docgen, not a performance claim for ZXSH or all gates. Returning to previously compiled content after actual edit still recompiles, so this is not a content-addressed multi-version cache. Never share this mutable staging slot among concurrent writers, and do not alter qualification paths.

Next: extend the existing locked private development staging helper to an opt-in package selection and verify the actual helper on the exact stable source; preserve separate gate builds and reject dependency trees incompatible with staging. Source-version churn and self-hosted backend require separate measurement; no default policy change.
