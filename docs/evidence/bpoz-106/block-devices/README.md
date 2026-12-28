# BPOZ-106 actual lazy private-fixture block-device discovery

## Exact sources

Pinned reference `b29303014`, `src/modules/linux/block.rs` blob
`b286542d6fe6a72109d7b8781fac0c1df74087f0`: `block_devices_impl` collects
raw sysfs paths and lossy visible names, sorts by /dev path, then
`BlockDeviceStream::next` reads attributes and partitions on each pull.
`read_sysfs_i64` is read_to_string, Unicode trim, signed decimal parse with
malformed text -> 0, unreadable/invalid UTF-8 -> caller defaults. Saturating
sector-count * logical-sector formula deliberately remains as in reference.

The real binary hardcodes /sys/block. All controlled fixture expectations
are consequently source-bound model controls, **not actual Rust binary
fixture observations**. No live /sys/block traversal, mount namespace,
physical device, privilege or host device mutation was performed.

- Frozen evaluator donor `a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35`,
  blob `52217b7601a38eb3019f33b639be5fb0b649403d`.
- Pure source `libs/sys/src/linux/block_discovery.zig`
  `de496781f0b59542170e42aa464d317c17828ac9`.
- Native host source `apps/zxsh/src/host_block_devices.zig`
  `efa51f15b97daeb1c0fc59d569f1ad88a17d00f3`.
- Existing exact ZXSH display codec `apps/zxsh/src/source.zig`
  `060555f25856acf3a21b6f0733771bf4fb2c5168`; reused by the adapter, not
  independently reimplemented. Raw path bytes never use the lossy codec.
- Narrow evaluator patch `57e927f12703b4ed668556da6e5e74265553495d` applied
  to the frozen donor yields `684010908b226075f27254e23fd5a7b6a2e06b15`.
  Apply only semantic hunks against reconciled evaluator, not entire donor.
  No full evaluator runtime execution is claimed.
- Prior independently generated 70-row eager counter/partition matrix
  `50eb14797cf49fce5d6ae0c49afe5285fb68e466` retained exactly.
- Native stable Zig 0.17.1 via the verified launcher extracted payload SHA
  `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`,
  ReleaseSafe, x86_64-linux-musl.

## Actual focused native qualification

- **5/5** host tests, including existing source scalar-offset test and four
  new controls: create names in non-sorted order; after acquisition change
  first device Unicode size/logical sector/flags and partition names, add
  late device (excluded), replace second raw-invalid-UTF8 name with new
  directory (visible lossy label same, raw IO reaches new content), remove
  third captured device (retained membership, current default fields).
  Partition labels include one exact malformed UTF-8 sequence and sorted
  p10/p2; file paths and display names remain distinct.
- Actual private root ENOENT/ENOTDIR/ELOOP acquisition failures; direct POSIX
  errno preserved and directory handle always closed on exit. No live root
  read; only private testing.tmpDir fixtures.
- Exhaustive Zig checkAllAllocationFailures sweep of acquisition and pulls,
  including raw-invalid-UTF8 labels and partition allocations. A deliberately
  failed pull does not advance membership; closing a partially consumed
  snapshot discards unread paths and retains ownership of the previously
  returned row. Idempotent close and final poison-deinit are distinct.
- Previous eager **70/70** source-bound matrix replayed unmodified on the
  refactored shared implementation, preserving public raw-byte eager API
  and all existing numeric/partition semantics.
- **11/11** pure counter controls, including Unicode White_Space and
  non-whitespace (BOM, U+001C, U+200B), embedded space, underscores,
  overflows, malformed UTF-8 and minimum signed value.
- Actual pinned ziglint, fmt --check and frozen patched evaluator AST clean.
  First compile identified an overbroad acquisition error type; narrowed
  append/acquisition to OOM and pull to OOM/Canceled. Lint identified
  deprecated utf8Decode and destructor Z030; use iterator codepoints and
  explicit close plus conventional poison-deinit. All native tests rerun
  on the final exact source.

Logs SHA-256:
```
fc63e8ff2b8749caa38a9af646a6c827a360294467814308eacf2f0541bedf92  host-test.log
fd4f89ad3f9d1aea364f894bdec32a3466f64c34c4996136b594da02ae315337  eager-test.log
6cc5407d4c23930b10d7a49a2ee3918cff72d1c0e36c4ad07273925d17b8f3bf  counter-test.log
```

## Reproduction / integration hold

Use the repository's verified pinned launcher and exact candidate source
from a private working directory, with absolute scoped paths ZIG, SYS
(libs/sys/src), HOST (apps/zxsh/src/host_block_devices.zig) and EVIDENCE:

```sh
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl -lc --dep sys \
  -Mroot="$HOST" -Msys="$SYS/root.zig"
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl -lc --dep sys \
  -Mroot="$EVIDENCE/independent-block-discovery.zig" -Msys="$SYS/root.zig"
"$ZIG" test -OReleaseSafe -target x86_64-linux-musl -lc "$SYS/linux/block_discovery.zig"
```

Convergence must integrate two exact source files and only evaluator patch
hunks, then register host tests in app native suite and counter test under
existing sys test root (avoid duplicating test registration). The stream
source is live, never a directory_snapshot or fake; existing fake branch is
untouched. Before each acquisition/pull the evaluator checks cancellation,
uses normal stopPull/leave/release logic, and closes on early abandonment
and end. The shared pure pull preserves an unconsumed entry on Canceled/OOM.
Actual evaluator interruption and physical read observations remain held
pending full native product and authorized hardware gates.
