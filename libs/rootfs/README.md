# rootfs (port)

Kernel-confined, descriptor-relative filesystem operations and staged
publication for Zig 0.17.1. The durable-publication design and the replace,
create and keep policies are ported from
`pedronaugusto/airlock@8019c0e`; the byte-exact donor snapshot is in `donor/`.

## Contract

- `Root.open` opens a trusted root directory descriptor. All later lookups
  are relative to it and confined by the kernel: `openat2` with
  `RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS` on Linux 5.6+, and `openat` with
  `O_RESOLVE_BENEATH` on macOS 26+. There is no prefix-string check. The Linux
  bits are the `how->resolve` values from `include/uapi/linux/openat2.h`:
  `RESOLVE_BENEATH` is `0x08`, while `0x01` is `RESOLVE_NO_XDEV`, which does
  not confine same-device symlinks.
- `Root.openFile`, `stat`, `mkdir`, `rename`, `unlink`, `removeDir`, `symLink`
  and `readLink` operate on confined parent descriptors. Mutation paths
  additionally refuse symlinks in parent components, as XSH does. Absolute
  paths and `..` components are rejected before any syscall.
- `confine.openObservation` opens beneath a descriptor and keeps the kernel's
  errno. Its `.read_no_symlinks` and `.directory_no_symlinks` access modes refuse a symlink in any component
  with `ELOOP` (`RESOLVE_NO_SYMLINKS`, `O_NOFOLLOW_ANY`), as XSH's
  `OpenOptions::no_symlinks` does.
- `publication.writeFile` stages bytes under an exclusive temporary name in
  the destination's directory, writes them through `std.Io`, syncs the file,
  renames it into place and syncs the directory. `Policy.replace` renames over
  the name; `.create` refuses when the name is taken; `.keep` leaves an
  existing file and reports it. `require_regular_or_absent` rejects a symlink
  or directory target as XSH's `replace: "regular_or_absent"` does.
- A fault before the rename leaves the old destination, and one after it
  leaves the new one. `error.PublishedNotDurable` reports a directory sync
  that failed after a successful rename; `Options.diagnostics` receives the
  underlying sync error, and `cleanup_error` reports a failed removal of the
  staged temporary file without masking the caller's error.
- `xattr` operates on a descriptor the rooted layer already checked: `fgetxattr`,
  `fsetxattr`, `flistxattr` and `fremovexattr` on Linux and their `f*` forms on
  macOS. Symlink operations use that confined parent descriptor plus its leaf
  name (`/proc/self/fd` on Linux, `F_GETPATH` on macOS). Names use the donor's
  portable grammar or raw native names; `setWithModeName` accepts XSH's
  `upsert`, `create` and `replace` and refuses other spellings before a syscall.
  `getWith` returns the shortened value when it shrinks during retrieval and
  `error.Changed` when it keeps growing past the bounded retries.
- `acl` captures and restores native ACLs through the same descriptor: Linux
  reads and writes `system.posix_acl_access` and `system.posix_acl_default`
  with the raw-name xattr adapter; macOS uses `acl_get_fd_np` and
  `acl_set_fd_np`. `sparse` reads extents with SEEK_HOLE/SEEK_DATA and punches
  holes with `fallocate` or `fcntl(F_PUNCHHOLE)`. `preservation` composes them
  with mode, owner and timestamp capture; a copy drops setuid/setgid when the
  destination owner differs, as XSH does.
- Allocating functions (`get`, `list`, `capture`, `encodeLinux`,
  `portableLinux`) return caller-owned memory; `deinit`, `freeXattrs` and
  `NameList.deinit` release it with the same allocator borrowed by the call.
- `transfer` is the tree engine over those primitives. `copyData` counts
  logical, streamed, kernel-copied and hole bytes, refuses a source shorter
  than its stated length and polls cancellation between chunks. It copies
  between the two already-open descriptors at explicit offsets and leaves
  both file positions where the caller had them. On Linux each data extent
  is copied with `copy_file_range`, at most 8 MiB per call, as XSH's Linux
  copy does; a refusal tied to the descriptor pair, filesystem or a syscall
  filter (`EXDEV`, `EINVAL`, `EOPNOTSUPP`, `EBADF`, `EPERM`) or a call that
  makes no progress continues that one transfer through the 64 KiB buffered
  path from the offset reached, and only `ENOSYS` stops later transfers
  from trying. Data-path errors such as `EIO` and `ENOSPC` fail the
  transfer. A call in progress is not interrupted by cancellation.
  `copyDataWith` takes a `CopyOptions` whose `kernel_copy = null` forces
  the buffered path. XSH tries a `FICLONE` reflink before
  `copy_file_range`; this package does not, and relies on filesystems such
  as Btrfs that reflink within `copy_file_range`. `transferTree` walks with
  confined descriptors, keeps repeated `(device, inode)` pairs as hardlinks,
  recreates symlinks and sparse files, and checks mount identity on every
  directory. `workerCount` bounds requested workers by the descriptor budget
  and refuses an explicit request above it. `planExact` and `planInto` decide
  collision actions before mutation; `decide` implements the error, skip,
  replace, merge and same-entry matrix. `publishTree` transfers into a private
  `.fdu-quarantine-v2-` directory, journals the stage and the displaced
  destination, publishes with an atomic swap, and retires the capture only
  after its journal records are synced. `recover` restores a capture that was
  not retired and retains a journal whose header, owner, mount or identity no
  longer matches the live tree. `discardJournals` deletes journals after
  inspection. `authorize` offers a boundary callback at every journal step.

## Tests

- `root_test.zig` plants a symlink to a file outside the root and races a
  swapper against confined opens; no successful open may read outside bytes.
  Its Linux-only symlink case checks that read, write, create and stat refuse
  a path whose ordinary symlink leaves the root while the same operations keep
  working through a symlink that stays inside; it prints an explicit skip on
  macOS, where `O_RESOLVE_BENEATH` already decides those lookups.
- `confine.zig` pins all six UAPI resolve values and the exact `openat2` mask,
  so a neighbouring constant drifting into the mask fails the unit lane.
- `publication_test.zig` sweeps every fault site with `libs/shakedown` over
  zio's `std.Io` and checks that the destination is always old or new.
- `xsh_contract.zig` replays the seventeen cases recorded under
  `tests/xsh-contract/rootfs` against XSH `88c37ad`; seven port the
  `tests/fs_transfer` copy, tree, publication, preservation, interruption and
  policy suites, and the rest cover xattr and metadata preservation.
- `transfer_test.zig` checks short sources, cancellation, sparse accounting,
  kernel-copy progress followed by a pair-specific refusal, a kernel-copy
  failure after its effect, early kernel-copy exhaustion before a short
  source, cancellation between kernel copies, the errno classification, and
  the default and forced-buffered paths on a sparse file with preserved file
  positions,
  raw-byte names, hardlink groups, nested mounts, worker budgets, collision
  decisions (including refusal to replace a hardlink of the source),
  quarantine publication and recovery. It walks every
  `Boundary` with an injected failure and sweeps every staging and journal
  site with `shakedown.everyFault` (short I/O, cancellation, allocation
  failure, ordinary errors and lost answers); every run leaves a complete
  destination or a journal that recovery accepts.
- `metadata_test.zig` proves that descriptor metadata follows an inode after
  its path is renamed, that timestamps keep nanoseconds and dates past
  2038, exercises strict xattr modes and symlink follow
  control, compares Linux ACL bytes with a `setfacl`-shaped fixture, checks a
  native macOS ACE, and checks that holes survive a descriptor copy. The
  Linux ACL fixture test needs a filesystem with POSIX ACL support; set
  `BPOZ_ACL_DIR` to a writable directory on such a filesystem (for example a
  container tmpfs) to run it. Without the variable that case returns without
  asserting.


## Differences from XSH

- The ZSH/XSH value layer, validated path literals, trace events and
  `host_path` are out of scope; this library is the confined filesystem
  primitive beneath them.
- `stat` returns `std.posix.Stat` rather than XSH's metadata record, and
  `rename` uses `Io.Dir.renamePreserve` for non-replacing renames (the
  standard library's atomic path where available).
- airlock's durability levels, batches, locks, file identity, volume
  detection and Windows support are not imported. Publication uses one
  file sync and one directory sync and reports only success or
  `PublishedNotDurable`.
- xattr_stream's Windows adapter, FFI and CLI, and difz's Finder info,
  birth time, hardlink transport and Windows ACL transport are not imported;
  rootfs targets Linux and macOS. Size-query retries are bounded at four
  attempts rather than XSH's eight, and a value still changing after the
  bound reports `error.Changed` where XSH reports `EAGAIN`.
- Filesystems that do not report SEEK_HOLE/SEEK_DATA return no extents; a
  copy on such a filesystem preserves bytes but cannot promise physical
  holes. Native ACL bytes are opaque across origins: only a Linux-to-Linux
  or macOS-to-macOS capture can be restored without translation.
- The symlink race test asserts confinement, not a particular interleaving:
  some opens are refused and the rest see only bytes from inside the root.
- Supported transfer targets are macOS arm64 and Linux x86_64 or aarch64
  (glibc or musl). The confined root already decides Linux and Darwin lookups;
  other operating systems are not supported rather than falling back to
  unconfined paths.
- The transfer engine targets the Rust substrate at `88c37ad`, not the
  script-visible `fs.copy_tree`: the latter does not preserve hardlink groups
  and can leave a destination behind when a FIFO is refused, while the
  journaled engine refuses before mutation. The contract cases record only
  the observations both surfaces share. `std.Io.Dir` has no exchange call, so
  the swap uses `renameat2(RENAME_EXCHANGE)` or `renameatx_np(RENAME_SWAP)`
  and falls back to a journaled two-rename sequence. Faults are injected at
  adjacent `Io` record-write and sync sites, not inside the raw swap syscall.
  The Rust engine also has sync, delete and incremental sync modes, flag
  deferral, batch retirement and an inherited-descriptor lock; only the
  transfer, replacement, merge and recovery paths needed here are ported.
  Observation timestamps and mount IDs come from `statx`/`fstat`, and a
  symlink's timestamp and inode-flag finalization is not reproduced.

## License

MIT; see `LICENSE`. The airlock donor's license and README are in
`donor/airlock/`; `donor/xattr_stream/` carries MIT and `donor/difz/`
carries BSD-3-Clause.
