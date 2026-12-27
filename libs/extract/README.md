# extract

Verified, budgeted, rooted archive extraction for Zig.

`extract` and `extractFrom` read a TAR archive, optionally wrapped in a gzip
member, into a private staging directory and publish it only after the whole archive and
its outer decoder validate. It builds on `libs/archive` for the TAR reader,
`libs/compress` for gzip, and `libs/rootfs` for confined filesystem operations
and staging. It does not modify those packages.

## Contract

```zig
const std = @import("std");
const extract = @import("extract");
const rootfs = @import("rootfs");

fn unpack(io: std.Io, gpa: std.mem.Allocator, bytes: []const u8) !void {
    var root = try rootfs.Root.open("/path/to/destination-parent");
    defer root.close();
    var budget = extract.budget.Budget.init(.{}, null);
    const report = try extract.extract(io, gpa, .{
        .root = root,
        .destination = "unpacked",
        .archive = bytes,
        .compression = .gzip,
        .budget = &budget,
    });
    std.debug.assert(report.entries > 0);
}
```

- `extractFrom(io, gpa, request, source)` reads the archive from a borrowed
  `*std.Io.Reader` incrementally: each entry is staged as its bytes arrive,
  so a path or process-stream archive is never held in memory. `extract` is
  the same call over a fixed reader of an in-memory archive. A source whose
  own buffer is smaller than the gzip decoder needs is read through a 4 KiB
  buffer of extraction scratch. On failure the source's position is
  unspecified; a failure of the source is `error.IoFailed` and an early end
  is `error.Truncated`.
- Entries are written under a unique `.xsh-extract-*` directory that is
  private to the extraction. Nothing is published while entries are being
  read.
- The TAR reader must reach and validate both end-of-archive blocks and a
  clean trailer. A corrupt trailer, a truncated body, a bad gzip checksum or
  an unsafe member name fails the whole extraction; the destination keeps its
  previous state and no staging directory is left behind.
- A fresh destination is published by one rename of the stage. An existing
  directory is merged entry by entry after a check of the whole archive for
  collisions. With `collision = .replace` a file or link gives way to
  anything, and a directory gives way to nothing but is merged with another.
  What is replaced is set aside in a `.xsh-extract-*.old` directory in the
  destination, so its name is missing for a moment. A merge that stops puts
  everything back. Nothing else may change the destination during the call:
  what can't be put back then stays in that directory. Publication is
  not durable: this package does not fsync staged files or the parent
  directory, so a machine crash after a successful rename is outside its
  contract, and so is a crash during a merge. Paths are confined through `rootfs.Root`; symlinks in a parent are
  refused by the confined lookup, and link members follow the selected link
  policy. Supported targets are the ones `rootfs` confines: macOS and Linux.
- `budget.Limits` caps total decoded bytes, one entry's declared size, the
  entry count, accumulated index bytes and live workspace. A charge over a
  limit fails before publication. The workspace charge is the call's fixed
  scratch, `extract.fixed_workspace` (TAR block and copy buffers, the gzip
  decoder and window, the source buffer; about 200 KiB), taken before
  anything is staged, plus every live allocation of the TAR reader's
  extension headers and sparse maps, which are released entry by entry, and
  what following one symbolic link takes, released before the next.
  Entry names kept for collision and hard-link checks are charged to the
  index budget instead. Each concurrent extraction has its own scratch, so
  N concurrent extractions use N times that workspace; the default 1 GiB
  limit is far above what any accepted archive charges. Symbolic links and
  directory modes are kept in memory until the archive is read, with their
  names charged to the index budget. `budget.Budget.cancellation` (the confined
  `rootfs.transfer.Cancellation` flag) is checked at entry boundaries, during
  bodies, before publication and during a merge; a cancelled extraction
  publishes nothing.
- Names are normalized like XSH's: absolute names, `..`, NUL bytes and empty
  components are refused. Symbolic links are `contained` by default, with
  `refuse` and `verbatim` policies available. Member filters and
  `strip_components` apply to names and hard-link targets. File modes drop
  set-user-ID, set-group-ID and sticky bits unless `modes = .exact`.
- `contained` follows each link through the other links of the archive and of
  an existing destination, and refuses the archive when one leads out of the
  destination. It also refuses a target with `..` after a name that is not a
  directory, because a later archive could put a link there. An archive that
  replaces a link is refused when that makes a link that stays in the
  destination lead out, also under `refuse`. Links are created only after
  that check, and no member is written through one. `verbatim` checks
  nothing.
- A directory gets its mode after its members, so a read-only one can have
  members. The merge needs write permission on a new directory that it
  moves, so only root can merge a new read-only one into an existing
  destination. Directories that exist keep their mode.
- Hard links must name an earlier regular file of the same extraction.
  Character devices, block devices, FIFOs and other unsupported entry kinds
  are refused.

## Differences from XSH

The behavioral oracle is XSH `88c37ad65c5261e6b0ca11ace62347496119a425`,
specifically `crates/xsh-archive/src/extract.rs`, `budget.rs` and
`tests/xsh/stdlib/archive.xsh`.

- The API takes a reader or in-memory bytes and an explicit `rootfs.Root`;
  XSH opens paths and process streams through its own adapter layer and
  feeds a `Stream[Bytes]` through a bounded channel. ZIP, which needs a
  seekable input in XSH, is not accepted by this entry point.
- XSH's module exposes only output, entry-size and entry-count overrides.
  This package also exposes index-byte and workspace limits.
- Ownership application is present in the policy type but not performed:
  this package never changes a file's uid or gid. XSH applies them only when
  `ownership = .apply`.
- Special-file creation (`special = .create`) is not implemented; those
  entries are refused. XSH can create FIFOs and device nodes.
- Link checks and merges follow ZXSH's `apps/zxsh/src/archive_extract.zig`
  rather than that baseline, which judged a link by its text alone and left a
  stopped merge half done. Unlike ZXSH, this package doesn't exchange the old
  and new entry in one step, doesn't recognize what another program changed
  during the merge, and doesn't report where it kept an old entry.
- The gzip outer decoder is verified by reading the member through the end
  of its trailer. Other outer codecs are not accepted by this entry point.

## Verification

`./zig build test-unit -Dmodule=extract` runs the budget, cancellation and
fault-sweep tests, the reader-fed tests in `tests/stream_test.zig` (later
bytes withheld until earlier entries are staged, a corrupt gzip trailer and
a source failure after staging, cancellation from the source, workspace
refusal and per-entry release of TAR extension headers), the link and merge
tests in `tests/merge_test.zig` (a stop and a fault at every step), plus a replay of the cases under
`tests/xsh-contract/extract`. Those cases were recorded with
`scripts/xsh-oracle.sh` at the baseline above and name their origin in each
`case.zon`.

`./zig build fuzz -Dmodule=extract -Dfuzz-runs=100K` extracts two generated
archives into one directory: each gets there whole or changes nothing, and no
link leads out of the result.
