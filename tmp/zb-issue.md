A fuzz test that fails during mutation is reported as a successful build. `zig build --fuzz` prints the failure and saves the crash input, but the build summary counts the test as passed and the process exits 0.

Toolchain: zig 0.17.1 from release-9572e4f3f4438a9abb2a97fb33c78e8488ad1e25 (aarch64-apple-darwin).

Reproduction (two files in an empty directory):

```zig
// test.zig
const std = @import("std");
test "mutation failure" {
    try std.testing.fuzz({}, struct {
        fn run(_: void, smith: *std.testing.Smith) !void {
            var buf: [16]u8 = undefined;
            try std.testing.expectEqual(@as(usize, 0), smith.slice(&buf));
        }
    }.run, .{ .corpus = &.{""} });
}
```

```zig
// build.zig
const std = @import("std");
pub fn build(b: *std.Build) void {
    const test_exe = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test.zig"),
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
    }) });
    b.default_step.dependOn(&b.addRunArtifact(test_exe).step);
}
```

`zig build --fuzz=10K --summary all; echo $?` prints `error: test 'test.test.mutation failure' exited with code 1; input saved to '.../f/crash'`, then `Build Summary: 3/3 steps succeeded; 1/1 tests passed`, and exits **0**. Expected: a nonzero exit and a failed step.

Cause: `lib/compiler/Maker/Fuzz.zig` `fuzzWorkerRun` catches `error.MakeFailed` from `run.rerunInFuzzMode`, prints the step's error messages, and returns `void`; nothing records the failure, so the summary and exit code reflect only the run before fuzzing. Other errors are logged and dropped the same way.

Fix direction: record the failure (for example, mark the step failed or set a flag on `Fuzz` that the maker checks after `fuzz.deinit`/the limited run) so a limited `--fuzz=N` run exits nonzero, and add a test with the reproduction above. Check whether upstream Zig master has the same code and leave an upstream draft if so.

Consumer: big-pile-of-zig BPOZ-21 (`./zig build fuzz -Dmodule=http --fuzz=10K` exits 0 after a frame-model failure).