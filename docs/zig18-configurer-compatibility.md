# Zig 0.18 experimental configurer compatibility cohort

This branch is source-only on exact stable main `8b0ea4c62c5fdf7ce8bc4af2779e6ac18e2d10dc`.
It is deliberately not a compiler upgrade or a claim that the package gate
is green. Keep production 0.17.1. The attached [source receipt](evidence/zig18-configurer-compatibility.json)
enumerates exact preimages and postimages.

## Evidence and safe scope

The latest actual package-list run, 52436868100, tested the earlier unmanaged
map repair 6bc8b237. It scored zero development packages: 57 configurer
diagnostics in 52 files. The historical stable 56 steps were exact, but the
current denominator must be measured, not assumed. The original gate's
failed-configuration-heading check remains mandatory even on a zero-status
`--help` response. No package-list run or package suite was launched here.

Across all 56 top-level package build scripts on the current base, the 48
existing `.development` checks now select the pinned builder root API via
compile-time reflection. Stable keeps its old field access and never enters
the new tracking branch; the dev configurer explicitly records missing or
present marker metadata before reading it. Each package stays self-contained
after standalone export: no new cross-package helper import, no fabricated
marker, no change to marker-error handling or test discovery.

Other source changes directly adapt the existing build graph:
- The root dependency name map is unmanaged with the same build allocator.
  The normal check remains an install dependency, not a replacement default.
  Looking up real dependency steps and module metadata still uses the
  original names/import iteration via the appropriate package context.
- Fastmem preserves its stable symbol-salt path and option serialization;
  on dev it retains the full root (including package subpath) and the same
  scalar/list/flag processing. TLS still makes its native/cross header
  decision from the same user-selected option keys.
- POSIX regex keeps the same pinned vendored header path; Ziglint still
  stats/walks the actual imported source owner's root and declares its
  existing file/directory dependencies.

The pinned stable compiler actually parsed all 50 files via standard-input
formatter. The same 15 preexisting formatter variants were left in place.
The development API was read directly from the 0.18.0-dev.2026+93ba569b8
archive; source API shape is not execution evidence. No production artifact,
lock, dependency, tested inventory or package result changed.

## Remaining blocker and next proof

The existing [translator hold](https://github.com/joshuarli/big-pile-of-zig/blob/3ff8f9746e3c7b9084c7af8942ab4ba4a85ec0d5/docs/zig18-translate-c-migration-hold.md)
still applies. The pinned dev compiler lacks builtin `addTranslateC` on ten
actual callsites. The official external candidate is translate-c
`97e75c54c6a70c7edd0f80ed138c7501f7e6bfdb` with Aro
`fdc1952d75806512b1230095b37129f21903876c`; do not assert a verified
translator package-manager content hash from its tarball SHA-256. The stable
builtin translation and absence of a production borrower remain unchanged.

Before a full discovery run, use a standalone marked and unmarked package
under **both** exact compilers. Require present -> removed -> recreated
marker transitions with a warm dev configure cache, original handling of
missing and inaccessible markers, identical install/check step behavior,
and stable no dev-only dependency. Confirm two distinct fastmem package
instances retain different dispatch symbol salts under dev; a single one-lane
successful package build does not prove isolation. Prove one real pinned
translator ABI fixture with native/cross headers, helper module inputs, and
provider linkage still under the consumer, then migrate the real ten calls
through a single build-only adapter. No generated host-only header stub.

Only run the archived fail-closed package-list gate (source e271748e)
once the coherent map, root, translator and option topology is in place and
the current stable inventory is captured anew. Do not replay the historical
float proof at 25766f34, run a package matrix or promote a pin in this tranche.
