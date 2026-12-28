# BPOZ-11 first native crypto proof (partial)

Source `1eff127617f1861dfbb416c9098407befc218a6e`, workflow
`20ccc9384646f7b67398a69b90ae6d26c0f85054`.
[Run 52232455871](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52232455871)
used max-parallel 1 on two native Linux musl architectures. Timing is held
for a quiet native host and owner sign-off remains separate. This branch
is evidence only, not a source or production release.

## AMD64 verified partial receipt

Job 161523149524 failed on the independent Rust and OpenSSL peer setup.
The exact original archive `amd64.zip` is Git blob
913d9a45d8450429a2a200642d248c36b7fa87f9, artifact 18024273006;
4,039,328 bytes, SHA256
8747a973ee397909b0fbe78f0e28fdd2b0190f46ccdbe9176ed48bfc9e6dfe8c
(matches GitHub metadata). All 22 contained files match its SHA256SUMS.receipt
and exact source/workflow/architecture identity. Raw archive preserved
unchanged so the receipt survives GitHub expiration.

Observed exact native results:

- Bundled Zig native setup passed.
- Crypto provider unit test: 65 passed, zero failed, 11 explicitly skipped
  (76 total). Named native ACVP ML-KEM/ML-DSA and CAVP AES/SHA and RFC ChaCha
  cases passed; full logs inside the archive.
- ReleaseFast known-answer/rejection vector result: 4,742 pass, zero fail,
  294 skip, 5,036 total. Native differential emitted 3,611 rows. **No
  independent Graviola comparison or TLS gate ran**.
- Vector results SHA256 1a13adda9c2995f53d75cf01f2d7b1a4ec871f73c47fad675d5ecbe926afc52d.
  Differential protocol SHA256
  75a95c25dd56a42ce5d98e93ab42b21a609bd647fbbe5c8b3e8730a06d15497c.
  Native differential results SHA256
  4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c.
- Both failed acquisition/peer steps ended at `command -v cc` exit127,
  which was an incorrect wrapper assumption. Actual pinned rustup was
  present; OpenSSL release archive and three pinned musl APK downloads
  verified, and Perl install completed offline. The authenticated
  fleet image configuration actually specifies
  /opt/llvm-musl/bin/clang, native CRT path, /usr/lib/libc.a, mold and
  Cargo target linker. Wrapper-only repair 5b72939569da5f6c9a45197690303b7781f3b1bc
  is staged inertly, source unchanged, and verifies exact compiler/CRT
  versions, hashes and static link execution before independent tests.

ARM64 is in progress at the time of this initial receipt. Do not combine
these partial results into a successful native crypto qualification.
