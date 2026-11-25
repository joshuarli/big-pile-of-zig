# Bundled Zig toolchain

The repository vendors official Zig Software Foundation 0.17.1 release tarballs in `toolchain/`. `./zig` is the only supported entry point; it never uses a compiler from `PATH`, a package manager, or the network.

Supported hosts: Darwin arm64, Linux x86_64, Linux aarch64.

## Host baseline

To launch the compiler, a host needs:

- A POSIX shell at `/bin/sh` and the `uname`, `dirname`, `pwd`, `mkdir`, `mktemp`, `mv`, `rm`, `sleep`, `awk`, `find`, and `sort` utilities.
- `tar` with xz support (`tar -xJf`).
- `sha256sum` or `shasum -a 256`.
- A writable `.work/` directory and roughly 430 MiB of free disk space per extracted host.
- Native execution support for the host architecture.

`minisign` is optional. When present, `./zig` also verifies the bundled `.minisig` signature; when absent, the sha256 check still applies. No network access, daemon, or service is used by the launcher.

Platform SDKs and runtimes are separate from this baseline:

- macOS native linking needs Xcode Command Line Tools (the macOS SDK).
- Linux native linking against libc needs the target's glibc development files.
- Cross-compilation needs the corresponding libc/sysroot; Zig does not fetch one.
- Building or running C/C++ consumers needs their own toolchain/runtime packages.

These prerequisites do not affect `./zig version`, `./zig env`, or purely Zig-native compilation.

## Offline verification

`toolchain/manifest.json` records the official origin URL, byte size, sha256, signature file, signing-key identity, and license for each archive. Its sha256 values were cross-checked against `https://ziglang.org/download/index.json` at import time. `toolchain/SHA256SUMS` is the checked-in copy the launcher reads, so no JSON parser or network request is needed at launch.

Each invocation:

1. Detects the host with `uname -s` and `uname -m` and selects one pinned archive.
2. Hashes that archive and requires an exact match with `SHA256SUMS`.
3. Optionally verifies the detached signature with `minisign` and the checked-in `toolchain/zig.minisign.pub`.
4. Checks the filenames and bytes of the extracted payload against the host
   tree digest pinned in `zig`. On first use it extracts and verifies the tree
   under a lock before publishing it. Later invocations read and hash the
   cached files before launching the compiler. Symlinks and special files
   are rejected.
5. Executes the version marker check, sets `ZIG_LIB_DIR` to that tree's `lib`, and `exec`s the bundled executable by absolute path with all arguments passed through.

Extraction uses an atomic `mkdir` lock, a unique temp directory, and a final `mv` into place. Stale locks are released after their recorded PID is gone. An existing but unverified target is never overwritten; remove it manually to retry. `.work/` is ignored through `.git/info/exclude`, not `.gitignore`.

The signing key is the Zig Software Foundation release key published on `https://ziglang.org/download/`, key id `863aad8d55e700d9`. Official signatures use the `.minisig` suffix, not `.sig`. Neither `https://ziglang.org/key/zig.minisign.pub` nor `https://ziglang.org/download/zig.minisign.pub` exists (both return HTTP 404), so the key was imported from the official download page.

Minisign 0.12 verified all three archive signatures and signed comments on
2026-11-25. With `minisign` on PATH, `./zig version` returned `0.17.1` on
Darwin arm64, an arm64 Linux VM, and an emulated Linux x86_64 container.
The result is recorded in `toolchain/manifest.json` under
`minisign.verification`. [Minisign 0.12 release](https://github.com/jedisct1/minisign/releases/tag/0.12)

## Adding a host archive

1. Confirm the host appears in `https://ziglang.org/download/index.json` and note its `shasum` and `size`.
2. Download the tarball and the sibling `.minisig` from `https://ziglang.org/download/0.17.1/` into `toolchain/`.
3. Add the sha256 line to `toolchain/SHA256SUMS` and a host entry to `toolchain/manifest.json` (URL, byte size, signature, archive root, executable, lib directory).
4. Verify the archive checksum and extract it into scratch space. From the
   archive root, run `find . -type f -exec sha256sum {} + > ../files`,
   `LC_ALL=C sort ../files > ../sorted`, and `sha256sum ../sorted`. Pin
   that digest with the host mapping in `./zig`.
5. On that host, run `./zig version` and `./zig env` and confirm both paths point inside `.work/toolchain`.
6. Document any extra SDK or runtime prerequisite in the host baseline section above.

To change versions, replace the archives, signatures, manifest, checksums, and the `version` in `./zig` together; do not mix compiler versions in the active tree.
