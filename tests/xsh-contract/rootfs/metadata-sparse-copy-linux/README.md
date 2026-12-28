# Linux sparse-copy observation

This is the sibling of `../metadata-sparse-copy`, not a replacement. The
original foundation receipt records a filesystem that did not report holes.
This fixture's `expected.zon` is intentionally absent until the native run;
do not hand-author it or merge this branch without it.

Record on native Linux x86-64 musl. Use the repository's pinned Zig launcher,
XSH foundation checkout `88c37ad65c5261e6b0ca11ace62347496119a425`, and one
writable local filesystem for Zig's `.zig-cache/tmp` and the Rust probe's
`TMPDIR`. On a native musl host the oracle explicitly passes that same host
triple to Cargo, keeping static-CRT and linker ABI flags on the debug target
instead of the compiler-host proc macros. The existing macOS debug source
recording and nonfoundation verification paths are unchanged. Record the mount/filesystem, kernel and toolchain identities.

1. Run `./zig build test-unit -Dmodule=rootfs -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe`.
   The new test checks the exact source descriptor with Linux `SEEK_DATA`
   and `SEEK_HOLE` before calling the library. Require its `source gap`
   receipt. Before recording, a missing observation deliberately fails the
   test. A capability skip is not qualifying evidence.
2. With `XSH_REPO` set to the authorized Rust checkout and `TMPDIR` on
   the same mount, run
   `scripts/xsh-oracle.sh record tests/xsh-contract/rootfs/metadata-sparse-copy-linux`.
   Then rerun it in `check` mode. Require an actual observation; do not
   substitute a release binary or reuse the macOS capture.
3. Rerun the Zig command and review both stdout and effect bytes. The test
   compares the returned transfer hole-byte counter, the actual destination
   extent and exact file contents and size. Confirm the old fixture is
   byte-for-byte unchanged. Only after these checks remove this note's
   pending marker and mark the ticket qualified.

The current ZXSH reference proof uses the native `fs_prims.xsh` test as
end-to-end coverage. It is not the independent rootfs fixture recording.
