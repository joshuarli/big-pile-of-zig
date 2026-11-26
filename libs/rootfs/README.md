# rootfs (port)

Kernel-confined, descriptor-relative filesystem operations and staged
publication for Zig 0.17.1. The durable-publication design and the replace,
create and keep policies are ported from
`pedronaugusto/airlock@8019c0e`; the byte-exact donor snapshot is in `donor/`.

## Contract

- `Root.open` opens a trusted root directory descriptor. All later lookups
  are relative to it and confined by the kernel: `openat2` with
  `RESOLVE_BENEATH | RESOLVE_NO_MAGICLINKS` on Linux 5.6+, and `openat` with
  `O_RESOLVE_BENEATH` on macOS 26+. There is no prefix-string check.
- `Root.openFile`, `stat`, `mkdir`, `rename`, `unlink`, `removeDir`, `symLink`
  and `readLink` operate on confined parent descriptors. Mutation paths
  additionally refuse symlinks in parent components, as XSH does. Absolute
  paths and `..` components are rejected before any syscall.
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

## Tests

- `root_test.zig` plants a symlink to a file outside the root and races a
  swapper against confined opens; no successful open may read outside bytes.
- `publication_test.zig` sweeps every fault site with `libs/shakedown` over
  zio's `std.Io` and checks that the destination is always old or new.
- `xsh_contract.zig` replays the five cases recorded under
  `tests/xsh-contract/rootfs` against XSH `88c37ad`.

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
- The symlink race test asserts confinement, not a particular interleaving:
  some opens are refused and the rest see only bytes from inside the root.

## License

MIT; see `LICENSE`. The donor's license and README are in `donor/airlock/`.
