# BPOZ-17 focused allocation-failure qualification

- Source: 45e87c79f43fdc98bcb1404134264af424014711, exactly two changed blobs. Source branch `wip/bpoz-17-docgen-tracy`.
- `tools/docgen/src/generate.zig` d1a4fbef5f9287c708af36acb19c6fae9f114595; `libs/tracy/src/root.zig` 9eeeff19fd648a41e376fbb8f5c4a90e87005099; validated before and after actual tests.
- Actual pinned launcher reported Zig 0.17.1, selected verified stable Linux x86_64 musl payload SHA256 aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051. Extracted exactly the four source packages, not full root.
- In each package directory: `zig build test -j1 -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe --cache-dir <isolated> --prefix <isolated> --summary all`. Compile/run actual native package test steps. `zig fmt --check tools/docgen/src/generate.zig libs/tracy/src/root.zig` and exact previously built Ziglint (source d5d78f073c26db562b1b0c82d12f43aa2776ed2f) both exit 0, no diagnostics.
- Docgen 22 library + 8 CLI tests pass, including logical-allocation failure injection at every observed allocation through real generation of both JSON and HTML; caller-owned arenas cleaned using testing allocator; exact reference rendered bytes. The independent negative control restored only original `return std.zig.string_literal.parseAlloc(allocator, lit) catch null;` in a separate source copy, then ran `zig test -OReleaseSafe -target x86_64-linux-musl --test-filter 'importPath cannot hide' src/root.zig`. The newly added regression actually fails at the original implementation.
- Tracy 7 unit + 3 guide examples pass; genuine vtable allocation delegation and forced resize/remap failure exercised for named and unnamed allocators. Default options disable Tracy client; no real C-enabled client assertion.
- Focused local native evidence only; root qualification matrix not run here. Remove only `tools/docgen` and `libs/tracy` debt rows after integration qualification, together with other BPOZ-17 candidate slices. No source or debt-row changes on this evidence branch.

## Raw test receipts

```text
testingx: Running 8 tests...
testingx: 8 passed, 0 failed, 0 skipped (of 8 total) in 0ms (seed: 0xb8d75d94)
ALL TESTS PASSED
testingx: Running 22 tests...
testingx: 22 passed, 0 failed, 0 skipped (of 22 total) in 54ms (seed: 0xf4388dd0)
ALL TESTS PASSED
Build Summary: 5/5 steps succeeded
test success
+- run test success 56ms
|  +- compile test safe x86_64-linux-musl success 47s MaxRSS:580M
+- run test success 1ms
   +- compile test safe x86_64-linux-musl success 30s MaxRSS:482M

testingx: Running 3 tests...
testingx: 3 passed, 0 failed, 0 skipped (of 3 total) in 7ms (seed: 0x87e656aa)
ALL TESTS PASSED
testingx: Running 7 tests...
testingx: 7 passed, 0 failed, 0 skipped (of 7 total) in 0ms (seed: 0xc4e968d)
ALL TESTS PASSED
Build Summary: 6/6 steps succeeded
test success
+- run test success 12ms
|  +- compile test safe x86_64-linux-musl success 30s MaxRSS:485M
|     +- options success
+- run test success 6ms
   +- compile test safe x86_64-linux-musl success 31s MaxRSS:466M
      +- options (reused)

1/2 root.test_0...OK
2/2 generate.test.importPath cannot hide an allocation failure as a missing import...expected error.OutOfMemory, found null
FAIL (TestExpectedError)
1 passed; 0 skipped; 1 failed.
error: the following test command failed with exit code 1:
/tmp/bpoz17-docgen-tracy/cache-negative/o/74f89d9e68c978c7d59cc8649f7433e0/test --seed=0x9ac90ce1
negative test exit=1

```
