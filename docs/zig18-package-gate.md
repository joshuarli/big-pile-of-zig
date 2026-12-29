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
