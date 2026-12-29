# Development Zig package discovery repair

This is an isolated follow-up on the experimental branch at
`8e124e85aa99ad8bbca9ff20cca88cdb92a1a03f`. The stable compiler and candidate
pins are unchanged. No full package suite or product is claimed here.

The historical two-architecture Development Zig job 52068968554 ran the float
fixture but tested zero packages. A failed `zig build --help` was masked by a
successful awk at the end of the POSIX shell pipeline. The old run reported
ambiguous operators in two encoding layout generators. This change gives
both expressions the grouping 0.17.1 used: shift before OR in
`japanese_paged.zig`, and shift, mask, then compare in `runs.zig`.

`scripts/zig-dev.sh package-list` now performs discovery only, preserves both
compiler logs, rejects either failed help command, and requires nonempty,
unique inventories that match exactly. The package runner uses that list and
also checks that it scored every listed test step before consulting the
expected known failures.

## Focused first native check

With the existing signature-verified compiler prefix and a native x86-64
runner, do not trigger the old full workload. Run:

```sh
scripts/zig-dev.sh fetch
scripts/zig-dev.sh package-list
./zig build test-unit-encoding --summary failures
ZIG_CANDIDATE_PREFIX="$PWD/.work/zig-dev/prefix" \
  ZIG_CANDIDATE_VERSION=0.18.0-dev.2026+93ba569b8 \
  ZIG_CANDIDATE_PAYLOAD_SHA256="$(cat .work/zig-dev/payload)" \
  ./zig build test-unit-encoding --summary failures
```

Archive both raw build-help outputs, stderr, exact sorted inventories, and
unit outcomes. If the candidate reports another error before listing steps,
record it as the next actual blocker; do not infer package support from a
source-only change. Before a full experimental run, separately prove that a
failed help command, empty or duplicate inventory, changed inventory, and
missing scored step each give a nonzero result. No stable pin or release
change follows from this focused check.

## Native package-list-only result: HOLD

[Run 52436120972](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52436120972)
bound source `5e552c40170f8158805dfc01198861cfe863c5c4` and the two exact
versions on a native Linux x86-64 runner. It intentionally ran no package
suite. Stable provided [56 unique test-unit steps](evidence/zig18-package-52436120972-stable.steps)
(SHA-256 `e27cd32eb97b4a5bcc689f587b8ceca212a8390ea0c736d014b0ed3a4b450bca`). The development compiler
returned success for the option listing, but showed this exact heading:

```text
Steps:                    (unavailable due to build.zig compilation failure)
```

Its stderr began:

```text
build.zig:63:65: error: struct 'hash_map.Custom([]const u8,*Build.Dependency,hash_map.StringContext,80)' has no member named 'init'
        .dependencies = std.StringHashMap(*std.Build.Dependency).init(b.allocator),
                        ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~^~~~~
```

The two original generator diagnostics were absent. This next compilation
error prevented discovery of all candidate steps. The gate returned 1
rather than marking an empty inventory as green; **zero packages were
qualified**. The [actual logs and inventories](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52436120972/artifacts/18108778589)
are artifact 18108778589, verified independently at SHA-256
`a8b3246f2b286483d25bbd9f7597d750a4d28dc355ee05ea9b8abd731f8af3d3`.

The isolated successor uses `std.StringHashMapUnmanaged` and passes the
existing build allocator to insertion. Its presence and insertion signature
were checked directly in the pinned 0.18.0 development tarball. The gate now
also detects the explicit failed-configuration heading even when `--help`
returns 0, returning nonzero with the actual compiler stderr. This successor
is source-only and still needs one fresh `package-list` run before any
package tests or promotion can be considered.

## Final focused replay: HOLD, migration scope now broader

A single authorized [rerun 52436868100](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52436868100)
checked exact successor source `6bc8b237eb804377dd265c615458fc0d9cc365f8`.
Stable again listed the same 56 package steps, byte-identical to the archived
stable list above. Zig 0.18 returned 0 for the help options, but the failed
configuration heading was detected *before* scoring any candidate inventory;
the gate returned 1 and emitted the actual compiler stderr.

The earlier hash-map initialization and insertion errors were absent. The
next failures are broader Zig 0.18 build API changes: the actual logs contain
57 diagnostics from 52 source files.

| Compiler diagnostic | Count |
| --- | ---: |
| `Build.root` missing | 48 |
| `Build.addTranslateC` missing | 4 |
| `Build.user_input_options` missing | 2 |
| `Build.Dependency.builder` missing | 2 |
| `Build.default_step` missing | 1 |

The [complete stderr](evidence/zig18-package-52436868100-development.stderr)
is preserved here. The independently downloaded raw artifact
[18110005777](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52436868100/artifacts/18110005777)
was verified against SHA-256
`79bd1c98d0fb0f6e75c8f367d4cb31bca48c6f819ec0effb85110857f8d23601`.
This is a source/configuration API migration blocker affecting much of the
build graph, not a failed floating-point result.

**Stop experimental package qualification here** pending bandwidth after
the ZXSH reference delivery. No packages were tested and no production
behavior, pin, or main branch changed. Resume with a bounded experimental
build-API migration lane, and require exact inventory before a suite.
