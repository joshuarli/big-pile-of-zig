# Focused timing harness evidence

Tested the exact source-only timing harness staged at
d4e0a621d99e19b94c4fc7f73848fb3d300749f9. The qualification driver was
formatted and inspected, not compiled against its provider in this run.
There was no full crypto build, timing measurement, CI run, or production
approval.

- `timing_harness.zig` Git blob e4e34f41215e95331978a1902b55b56b87a5850b,
  SHA-256 19d3cacc7da18d10ba6d196d75b7a0dc853eeea8e96cb10c16fd1937067d98d6.
- `primitives.zig` Git blob 25c48a956acba8ce45f051a844c39e76049a22f5,
  SHA-256 1ba4efead8fcbe1dab81d411516fff8e8287af5c590cb4ab552eb2e3abb1ea4a.
- Native Linux x86-64 musl, Zig 0.17.1 pinned launcher, payload tree
  digest aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051.
- `fmt --check` on both files: exit 0, empty output.
- `zig test -target x86_64-linux-musl -OReleaseSafe timing_harness.zig`:
  exit 0, all four unit tests pass, exact output in
  `test.txt` SHA-256 52981e49acfad1a410948f11b89d96cc9039bef878b32b2f370283fb2ceb71b2.

The tests independently recreate the seeded expected secret bytes and
pair order for 64 cases per operation and compare the actual typed
payloads. They check both order classes occur, AES/ChaCha inputs carry the
selected key, and the SHA input is intentionally a repeatability-only
control. A callback counter checks executed iterations; the statistics
tests refuse constant/zero-variance and invalid distributions and
nonfinite results. Exact output text separates secret-class screens
from the repeatability control.

These are harness protocol/statistics checks, not measurements with the
production crypto provider. The actual native driver must still build,
the independent vector and graviola suites must replay on current
deployment targets, and a corrected screen needs real isolated timing.
No statement that side channels are absent has been made.

See the parent branch's native qualification plan for the actual
AMD64/ARM64 gate and the distinct owner approval hold.
