# extract

Verified, budgeted, rooted archive extraction for Zig.

`extract` reads a TAR archive, optionally wrapped in a gzip member, into a
private staging directory and publishes it only after the whole archive and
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
  entry count and accumulated index bytes. A charge over a limit fails before
  publication. `budget.Budget.cancellation` (the confined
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

- The API takes decoded bytes in memory and an explicit `rootfs.Root`; XSH
  opens paths and process streams through its own adapter layer.
- XSH's module exposes only output, entry-size and entry-count overrides.
  This package also exposes an index-byte limit and a workspace limit; the
  workspace limit is reserved and not yet charged.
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
fault-sweep tests plus a replay of the cases under
`tests/xsh-contract/extract`. Those cases were recorded with
`scripts/xsh-oracle.sh` at the baseline above and name their origin in each
`case.zon`.
