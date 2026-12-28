# BPOZ-106: read-only supervision primitives

Source candidate 83d2cc92d083855364b9eb9568db0714b06cdd08, base
7abd9d1b394a548e29559d563f3f44bd406c757c. Preceding candidate
185a7398775f86f359b86586575b35a52e740670 was rejected by actual testing.

## Evidence

Native Linux x86_64, pinned Zig 0.17.1 static-musl compiler payload tree SHA256
aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051.
The normal verified launcher ran:

```sh
./zig fmt --check libs/sys/src/linux/pid1.zig
./zig test -OReleaseSafe libs/sys/src/linux/pid1.zig
```

The source was materialized alone because it imports only std/builtin. No
stubs or fake syscall provider. Verify staged source blob
2d874456bf164c6c1194322ac641ead83b23f5e5 and SHA256
040b0e9be607bdec0faa01525a64cb42f62a55099d45a76e3a706698757439a7.
Final test executable ELF64 x86-64, static, no dynamic section or
interpreter; SHA256 d4a633ce81227190939878702374ca7f097ce6f4b27c4e45b81d50625e9942e0.

- v1: fmt exit1, test exit1 (3/4). Source SHA256
  a7e450073a893025ce60b9f188a764a5d232472e9a134bec92f6f0d3a5dbad15.
  Invalid observations mutated the union state tag prematurely because the
  switch was assigned into the live state before validation completed.
  Raw log SHA256 0c210a37667bdf81c76a787841e99ad56e32112b27295c43ebe9e1b3d700d229.
- v2: fmt exit0 (empty output SHA256 e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855);
  four tests passed (log SHA256
  dffe469b71dc4fce43d3d495e3b86dde72dbcea0e46d4c4bc5106c67e39888e8).
  The validated local next state is assigned only after success.

The checked cases include the GET output-pointer and success contract,
the Linux caller's actual read-only kernel observation, all 256 normal exit
codes, signals 1..64 and stop/core-dump/continue/no-event/foreign/invalid
controls. Expected kernel semantics come from
[PR_GET_CHILD_SUBREAPER(2const)](https://man7.org/linux/man-pages/man2/PR_GET_CHILD_SUBREAPER.2const.html)
and [wait(2)](https://man7.org/linux/man-pages/man2/wait.2.html), plus the
Linux UAPI `CLD_*` numeric constants.

No process creation, signaling, actual reaping, real partition I/O or PID1
host-state mutation was attempted. This is an owned-child event reducer and
read-only flag fix, not a qualified supervisor loop. Package/ARM64/macOS
qualification, real isolated supervisor orchestration, ZXSH integration and
the partition/storage scenarios remain separate work. No PR or hosted job
was started for this stage.
