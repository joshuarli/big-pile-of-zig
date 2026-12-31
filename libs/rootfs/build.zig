const std = @import("std");

fn developmentMode(b: *std.Build) !bool {
    b.root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("rootfs", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (!(try developmentMode(b))) return;

    const test_step = b.step("test", "Run confinement, publication and recorded XSH cases");
    // The regular-file confinement tests exercise rootfs's existing libc
    // openat/statx calls directly. Keep this link requirement on the test.
    const module_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    const run_module_tests = b.addRunArtifact(module_tests);
    test_step.dependOn(&run_module_tests.step);

    const zio = b.dependency("zio", .{ .target = target, .optimize = optimize });
    const shakedown = b.dependency("shakedown", .{ .target = target, .optimize = optimize });
    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "rootfs", .module = mod },
        .{ .name = "zio", .module = zio.module("zio") },
        .{ .name = "shakedown", .module = shakedown.module("shakedown") },
    };

    var test_artifacts: [5]*std.Build.Step.Compile = undefined;
    var count: usize = 0;
    for ([_][]const u8{
        "tests/root_test.zig",
        "tests/publication_test.zig",
        "tests/xsh_contract.zig",
        "tests/metadata_test.zig",
        "tests/transfer_test.zig",
    }) |file| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = imports,
        });
        const artifact = b.addTest(.{ .root_module = test_mod });
        const run = b.addRunArtifact(artifact);
        if (std.mem.eql(u8, file, "tests/xsh_contract.zig")) {
            // Cases live at the repository root, outside this package.
            run.setCwd(b.path("../.."));
        }
        run.has_side_effects = true;
        test_step.dependOn(&run.step);
        test_artifacts[count] = artifact;
        count += 1;
    }

    const check_step = b.step("check", "Compile rootfs tests without running them");
    check_step.dependOn(&test_artifacts[0].step);
    check_step.dependOn(&test_artifacts[1].step);
    check_step.dependOn(&test_artifacts[2].step);
    check_step.dependOn(&test_artifacts[3].step);
    check_step.dependOn(&test_artifacts[4].step);

    const bench_exe = b.addExecutable(.{
        .name = "rootfs-copy-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/copy.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "rootfs", .module = mod }},
        }),
    });
    const bench_run = b.addRunArtifact(bench_exe);
    bench_run.has_side_effects = true;
    b.step("bench", "Measure the default and buffered copy data paths").dependOn(&bench_run.step);
}
