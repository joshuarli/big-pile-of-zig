# BPOZ-17: StdX curated lint debt

Baseline `9decd4a6cbade1e78235ef3d85b0fccfa15f2ba6`, source candidate
`dc833b3bf2114b996b204da29b1775d907d47285`. Exact source capsule includes all 98
tracked Zig files under `libs/stdx/src`. The nine changed candidate blobs were
cross-checked against the revision-specific GitHub baseline and the exact
locally linted candidate via Git object identity.

The same static native Linux x86-64 ziglint used for the other BPOZ-17 slices,
SHA-256 `e78e339e68e398ce6a66841e0636e73072740b35d9e1ef50adf1fef043c67954`,
ran with the pinned Zig 0.17.1 lib:

```text
NO_COLOR=1 ziglint --zig-lib-path PINNED_ZIG_LIB --verbose ARM/libs/stdx/src
```

No rule filters, ignores or auto-fixes. Both arms built a module graph (no
simple fallback). The exported stdx module has no external package imports.
The exact scoped `zig fmt --check src` exited 0 for both arms.

| Rule | Baseline | Candidate |
| --- | ---: | ---: |
| Z011 | 9 | 0 |
| Z030 | 2 | 1 |
| Z036 | 3 | 0 |
| Z039 | 12 | 0 |
| Total | 26 | 1 |

Both full-rule lints exit 1. The sole candidate diagnostic is the deliberately
retained production deinit contract in `heap/size_class_pool.zig:82`. Raw
stdout/stderr SHA-256, including timing and path output (not performance
evidence):

```text
a4eda1022fe81de1b4c119d7a3f684c85fb0159875130ca38e3de22a500fe259  baseline
95ee3535fd346e66dc6d2ad9eadf8e0ad91405669d1eca6045f5c34f5da605f0  candidate
```

The pinned std.builtin alias is literally std.lang, and the deprecated
std.debug.runtime_safety value is literally builtin.mode.runtimeSafety().
The substitutions preserve both public type identity and the safety guard.
The arithmetic/bit-operation expressions now parenthesize intended product
before modulo and shift before mask/OR. The IPv4 expression is consistent
with the adjacent first-dot calculation. The log tests keep their exact
expected prefixes and suffixes. The unbounded set's documented deinit contract
already makes the wrapper unusable until reinitialized; assigning undefined
after the owned map is deinitialized enforces that contract.

Do not invalidate SizeClassPool after deinit: it intentionally resets the
same caller-owned backing, and its existing test creates and destroys a
second block after deinit, before deinitializing again. The wrapper's public
reset behavior is retained, with no exemption or test weakening.

Native stdx module/examples test, actual root lint, and platform gates remain
required before deleting the three cleared curated rule categories. Z030
remains explicit. No allocation-test debt, native execution, macOS, ARM64,
or performance claim is made by this source-only receipt.
