# BPOZ-11 corrected HKDF source, test-artifact locator failed

Source `0990320b6df3eaca5c725616cfce1813b7347541`; workflow
`a8be3d5330598cd12741fc294c24fd85483f2324`; run 52238756827.

AMD64 original proof ZIP 18026897949 (7,208,074 bytes,
SHA-256 `cf20aee014624c9ec86806f4246001ae6b32d0ba0688ce4d770295dd4c49a998`)
and all 29 manifest files independently verified. Native provider/ACVP/CAVP
65 passed, 11 skipped, vector stage passed, native 3611 raw result SHA
unchanged `4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c`.
Pinned static OpenSSL peer and actual TLS/Ed25519/ML-DSA tests all pass
(1087/15 skips, 28/1 skip, 10/10). Corrected Rust oracle tests **compiled**
offline successfully (13.45s), but were not executed: pinned nightly
Cargo places the test binary at
`release/build/bpoz-qualification-oracle/c507f05ed2aa4393/out/bpoz_qualification_oracle-c507f05ed2aa4393`,
not the old `release/deps` directory. The fail-closed gate stopped before
the tests, oracle value comparison was skipped. No boundary test credit.

Inert locator-only wrapper repair `f5663ec6b27da27f3c18b3fb75673b1ea588de1d`
accepts exactly one regular, non-symlink, executable under the exact
pinned target/package/hash-matched out path, verifies static linkage
before execution, and records the executable hash plus both named tests.
Standalone shell-only locator controls: unique accepted; absent,
multiple, wrong basename hash, symlink, and nonhex directory all refused.
This is not a substitute for actual pinned native execution.

ARM64 original proof ZIP 18027413206 (9,813 bytes, SHA-256
`bae9c348d91520ff9f13a383bd7823157d4950f492dc592688b6967159225dc4`)
and all 7 manifest files independently verified. The exact existing QA
image's package acquisition failed: `wget exited error 3`,
`xz-5.8.5-r0: v2 package integrity error`. All native runtime,
independent oracle and peer tests were skipped for ARM64. No bypass,
substitution or unsupported toolchain change; retry normal pinned QA
setup in the next exact locator-only workflow. Timing HELD and production owner sign-off separate.
