const std = @import("std");

fn developmentMode(b: *std.Build) !bool {
    if (comptime @hasDecl(std.Build, "root")) b.dependOnFileMetadata(b.path(".development"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    build_root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const test_filter = b.option([]const u8, "filter", "Run only tests whose name matches this substring");

    const process = b.addModule("process", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });

    if (!(try developmentMode(b))) return;

    const testingx = b.dependencyLazy("testingx", .{}) catch null;
    const zio = b.dependency("zio", .{ .target = target, .optimize = optimize });
    const runner: ?std.Build.Step.Compile.TestRunner = if (testingx) |dep| .{
        .path = dep.path("src/runner.zig"),
        .mode = .simple,
    } else null;
    const test_step = b.step("test", "Run the process acceptance tests");
    const check_step = b.step("check", "Compile the process acceptance tests without running them");

    const roots = [_][]const u8{
        "src/root.zig",
        "tests/acceptance.zig",
        "tests/donor_exchange.zig",
        "tests/donor_descendants.zig",
        "tests/post_fork.zig",
        "tests/xsh_replay.zig",
        "tests/exchange_readiness.zig",
        "tests/launch_policy.zig",
    };
    for (roots) |root| {
        const mod = b.createModule(.{
            .root_source_file = b.path(root),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "process", .module = process },
                .{ .name = "zio", .module = zio.module("zio") },
            },
        });
        const tests = b.addTest(.{ .root_module = mod, .test_runner = runner });
        check_step.dependOn(&tests.step);
        const run = b.addRunArtifact(tests);
        run.setCwd(b.path("."));
        run.has_side_effects = true;
        if (test_filter) |filter| run.addArgs(&.{ "--filter", filter });
        test_step.dependOn(&run.step);
    }

    const bench_exe = b.addExecutable(.{
        .name = "process-exchange-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/exchange.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "process", .module = process },
                .{ .name = "zio", .module = zio.module("zio") },
            },
        }),
    });
    const bench_run = b.addRunArtifact(bench_exe);
    bench_run.has_side_effects = true;
    b.step("bench", "Measure concurrent exchange and capture cost").dependOn(&bench_run.step);
}
