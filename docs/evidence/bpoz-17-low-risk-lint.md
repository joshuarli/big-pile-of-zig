# BPOZ-17: first curated Zig lint-debt slice (source qualification)

- Baseline `1911a0569818fbb7adc463d51d4fdd68dbe983cd`.
- Initial source candidate `b3c4cfe19f5409420814cfa46aa77f4159c00e0f` and final
  source candidate `ce2a730c393058a52a3a9ba9c32e9d799e4ba028`.
- The target scope consists of all 17 tracked Zig files in
  `libs/{extract,posix-regex,process,regex}/src`, checked by exact Git blob
  identity against the pinned revisions. The last candidate changes
  `Backtrack.zig` to blob `a5abfad537379683b561b93564877bbd34291f2d`;
  all other candidate files are unchanged from the initial candidate.
- The baseline capsule was extracted from the exact public GitHub revision archive:
  only Zig source files, build files and lock/config files from relevant packages
  were retained (754 files, 15141021 bytes). 326 recursively discovered dependency
  source blobs were independently cross-checked against GitHub's contents API.
- Native Linux x86-64 retained ziglint executable from the #215 docgen-output
  linter check, statically linked ELF with no interpreter,
  SHA-256 `e78e339e68e398ce6a66841e0636e73072740b35d9e1ef50adf1fef043c67954`.
  The pinned Zig 0.17.1 standard library was passed explicitly.
  No new compiler or linter build is asserted here.

## Actual full-rule scoped lint

For each arm and each package, invoke:

```text
NO_COLOR=1 ziglint --zig-lib-path PINNED_ZIG_LIB --verbose [MODULE_IMPORTS] ARM/libs/PACKAGE/src
```

No `--only`, `--ignore`, or `--fix` arguments. The selected arm is the working
directory. Both arms use the same unchanged dependency sources. Mappings are
`--module-import SOURCE_DIR NAME ROOT_FILE`:

- extract's source directory: archive, compress, rootfs (each package's src/root.zig);
- baseline compress's source directory: fastmem src/root.zig and vendored aegis
  src/root.zig;
- regex's source directory: spectra (baseline regex/donor/src/spectra.zig);
- posix-regex and process have no direct external module imports in their src.

This reproduces the directly relevant source scopes and module imports, not the
entire build-generated module graph. Generated fixture imports not created by the
source capsule and architecture-specific donor mappings are not asserted here.
All eight final invocations built a module graph; none reported simple lint
fallback. The actual repository `lint` build gate and native package tests remain
required.

| Package | Source files | Baseline exit / findings | Candidate exit / findings |
| --- | ---: | --- | --- |
| posix-regex | 3 | 1 / Z011: 2 | 0 / none |
| process | 7 | 1 / Z011: 18, Z039: 3 | 0 / none |
| extract | 4 | 1 / Z011: 13 | 0 / none |
| regex | 3 | 1 / Z011: 11 | 0 / none |
| Total | 17 | 44 Z011 + 3 Z039 | 0 |

SHA-256 of raw combined stdout/stderr, including verbose path/timing output
(not a performance measurement):

```text
51b8c8db73484f4618d3510264a7bab4313ee7c0c4ba14344690df07c988bed4  posix-regex baseline
9d564c7b988fa0fb885c7d8c5ac328270dfc73291a633e54223a61c2fc4da35b  posix-regex candidate
c93af8744e6aad7369fe7622806a96fea9d73e4bbafeab52a67747f85ce70463  process baseline
d159d7cb03b274ae05fa601b791b186e2f438ce8820cad5cb0e416af0b08982c  process candidate
e8cf22f28f9bacd11bf740c0175f69faa1228c9ca1ee21e8d2dc8ae311da0372  extract baseline
a43861d51495c6c7bd56c92b97741d565e51aecd944c77bdc1a88436f7de9888  extract candidate
4e1081dc2967c3a804210b07349194e4ee8d2cd37f214b5a350c0fb581b21521  regex baseline
65cf2fa101a31ad31e90520d3d77c13cc62521c4e5f6797b42662360c4704f44  regex initial candidate (1 remaining Z011, exit 1)
92e70ea1346f5652fd3b1a84c2b41f4a233f882c2e3c86c09172147aac05b568  regex final candidate
```

Source inspection confirmed the renamed std APIs are the exact pinned aliases or
allocator wrappers, and the three Z039 reports are the three shifts in one
bitmask expression (now explicitly parenthesized). Initial regex lint exposed
the additional deprecated dynamic-width utf8Decode call; the old implementation
directly dispatches to utf8Decode2/3/4, which the final candidate calls after the
same first-byte and bounds checks. Its new private test checks valid width/offset,
end-of-input, bad start/continuation, overlong, surrogate, out-of-range and
truncation. The exact extracted test was subsequently run natively as below.

Keep the five curated catalog rule entries until the root full-rule graph and
native library gates qualify the integrated source. No CI, native package test,
macOS, ARM64, allocation-debt, or performance completion claimed by this receipt.

## Native focused scalar test

Extracted the exact `Scalar`, `scalarAt` and complete new test (unchanged) from
candidate Backtrack blob `a5abfad537379683b561b93564877bbd34291f2d` into a
standalone Zig module by adding only `const std = @import("std");`. Fixture
SHA-256 `ab97bada7065a6b09c7ca5d1f64e90ed908c9f27718c9ad1a5d4eaec932b160e`.
Actual checked launcher Git blob `bc758a6e98254a97f0bf2bfa6177c7a3ac09a9ab`
verified the pinned Zig 0.17.1 payload tree SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.
With private caches:

```text
./zig test scalar.zig -target x86_64-linux-musl -O Debug
./zig test scalar.zig -target x86_64-linux-musl -O ReleaseSafe
```

Each actual native execution passed 1/1 test (0 failed). Both binaries are
static x86-64 ELF. Debug SHA-256
`821e9b7713b034be99105297ce78410363baaf38bbe805c0307db86f07297a3d`;
ReleaseSafe SHA-256
`fa551d8cb0767f9d5737590dcaa5fcdb3f6c6406658dab77866f940e1a026760`.
Both actual logs match SHA-256
`87bc423feb3fb8475ef78b8b464509f577d47b865c847dc37f3e0e7f62a8ea22`.
This checks the exact decoder and new assertions, not the integrated regex
library or the other package test suites.

The retained ziglint source build provenance is from
`d5d78f073c26db562b1b0c82d12f43aa2776ed2f`, using the same verified payload.
