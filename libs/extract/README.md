# extract

Verified, budgeted, rooted archive extraction for Zig.

`extract` and `extractFrom` read a TAR archive, optionally wrapped in a gzip
member, into a private staging directory and publishes it only after the whole archive and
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
  directory is merged entry by entry after a refusal pre-check; with
  `collision = .replace` each entry is replaced atomically. Publication is
  atomic, not durable: this package does not fsync staged files or the parent
  directory, so a machine crash after a successful rename is outside its
  contract. Paths are confined through `rootfs.Root`; symlinks in a parent are
  refused by the confined lookup, and link members follow the selected link
  policy. Supported targets are the ones `rootfs` confines: macOS and Linux.
- `budget.Limits` caps total decoded bytes, one entry's declared size, the
  entry count, accumulated index bytes and live workspace. A charge over a
  limit fails before publication. The workspace charge is the call's fixed
  scratch, `extract.fixed_workspace` (TAR block and copy buffers, the gzip
  decoder and window, the source buffer; about 200 KiB), taken before
  anything is staged, plus every live allocation of the TAR reader's
  extension headers and sparse maps, which are released entry by entry.
  Entry names kept for collision and hard-link checks are charged to the
  index budget instead. Each concurrent extraction has its own scratch, so
  N concurrent extractions use N times that workspace; the default 1 GiB
  limit is far above what any accepted archive charges. `budget.Budget.cancellation` (the confined
  `rootfs.transfer.Cancellation` flag) is checked at entry boundaries, during
  bodies, before publication and during a merge; a cancelled extraction
  publishes nothing.
- Names are normalized like XSH's: absolute names, `..`, NUL bytes and empty
  components are refused. Symbolic links are `contained` by default, with
  `refuse` and `verbatim` policies available. Member filters and
  `strip_components` apply to names and hard-link targets. File modes drop
  set-user-ID, set-group-ID and sticky bits unless `modes = .exact`.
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
- An existing destination is merged rather than journal-swapped. A fault
  during a `.replace` merge can leave earlier entries published; XSH has the
  same merge behavior and reports the count of published entries. The
  fault-sweep acceptance proof therefore uses a fresh destination, where one
  rename makes publication atomic.
- The gzip outer decoder is verified by reading the member through the end
  of its trailer. Other outer codecs are not accepted by this entry point.

## Verification

`./zig build test-unit -Dmodule=extract` runs the budget, cancellation and
fault-sweep tests, the reader-fed tests in `tests/stream_test.zig` (later
bytes withheld until earlier entries are staged, a corrupt gzip trailer and
a source failure after staging, cancellation from the source, workspace
refusal and per-entry release of TAR extension headers), plus a replay of the cases under
`tests/xsh-contract/extract`. Those cases were recorded with
`scripts/xsh-oracle.sh` at the baseline above and name their origin in each
`case.zon`.
