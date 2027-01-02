# Bundled Zig toolchain

`./zig` runs the pinned Zig 0.17.1 compiler from `laputa-systems/zig-build`.
`.github/tools.lock.json` records the producer, release tag, archive sizes
and SHA-256 digests. The same archives are committed in `toolchain/` so
source snapshots and relocated consumers can build offline.

## Host baseline

The launcher supports Darwin arm64, Linux x86_64 and Linux aarch64. It
requires a POSIX shell, standard file utilities, tar with xz support and
either `sha256sum` or `shasum`. It extracts archives into a writable
`.work/toolchain/` directory.

macOS native linking requires the macOS SDK from Xcode Command Line Tools.
Linux native linking against libc requires the target's libc development
files. Cross-compilation may require the target sysroot.

## Verification

`make verify-toolchain` checks that the archive digests in the lock match
`toolchain/SHA256SUMS` and verifies all three checked-in archives; the macOS
qualification workflow runs it. The launcher verifies the
selected archive on every invocation. It keys the local extraction by host
and archive digest, verifies the file tree before publishing it, and verifies
that tree again on reuse. The producer publishes a checksum manifest for these
archives. The checked-in release pin provides the reference for verification. It rejects symlinks and special files. The launcher
runs `bin/zig` by absolute path with `ZIG_LIB_DIR` pointing to the matching
`lib/zig` tree.

To move to a new release, regenerate the Zig entry in `.github/tools.lock.json`
with `buildlib tools lock zig --tag release-<revision> --lock .github/tools.lock.json`.
Verify the new archives against that lock before replacing the checked-in
files. Refresh `toolchain/SHA256SUMS` from the Zig entry. For each extracted
archive, compute the tree digest from the archive root and update the
corresponding host entry in `./zig`.

```sh
find . -type f -exec sha256sum {} + | LC_ALL=C sort | sha256sum
```

Run `./zig version`, `make test`, `make lint`, and the native qualification
jobs after refreshing the pin.

The qualification runtime checksum scripts intentionally accept `shasum -a 256`
as a portability exception: supported macOS installations provide `shasum` but
need not have GNU `sha256sum`. Both paths enforce the same locked SHA-256.
