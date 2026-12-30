const std = @import("std");

const test_files = [_][]const u8{
    "tests/wire_test.zig",
    "tests/linux_test.zig",
    "src/linux/storage_tests.zig",
    "tests/device_storage_contract.zig",
    "tests/unix_test.zig",
    "tests/xsh_contract.zig",
    "tests/netlink_test.zig",
    "tests/consumer_check.zig",
};

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("sys", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (comptime @hasDecl(std.Build, "root")) b.dependOnFileMetadata(b.path(".development"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    build_root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };

    const test_step = b.step("test", "Run sys unit, privileged and recorded XSH cases");
    const privileged_step = b.step("test-privileged", "Run privileged Linux cases, reporting not-run elsewhere");

    const contract_mod = b.createModule(.{
        .root_source_file = b.path("../../tests/xsh-contract/contract.zig"),
        .target = target,
        .optimize = optimize,
    });

    const testingx = try b.dependencyLazy("testingx", .{ .target = target, .optimize = optimize });
    const runner: std.Build.Step.Compile.TestRunner = .{
        .path = testingx.path("src/runner.zig"),
        .mode = .simple,
    };

    var artifacts: [test_files.len + 1]*std.Build.Step.Compile = undefined;
    for (test_files, 0..) |file, index| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "sys", .module = mod },
                .{ .name = "xsh_contract", .module = contract_mod },
            },
        });
        const artifact = b.addTest(.{ .root_module = test_mod, .test_runner = runner });
        const run = b.addRunArtifact(artifact);
        if (std.mem.eql(u8, file, "tests/xsh_contract.zig")) {
            run.setCwd(b.path("../.."));
        }
        run.has_side_effects = true;
        test_step.dependOn(&run.step);
        artifacts[index] = artifact;
    }

    const priv_mod = b.createModule(.{
        .root_source_file = b.path("tests/privileged_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "sys", .module = mod }},
    });
    const priv_artifact = b.addTest(.{ .root_module = priv_mod, .test_runner = runner });
    const priv_run = b.addRunArtifact(priv_artifact);
    priv_run.has_side_effects = true;
    privileged_step.dependOn(&priv_run.step);
    test_step.dependOn(&priv_run.step);
    artifacts[test_files.len] = priv_artifact;

    const check_step = b.step("check", "Compile sys tests without running them");
    for (artifacts) |artifact| check_step.dependOn(&artifact.step);

    const consumer_targets = [_]std.Target.Query{
        .{ .cpu_arch = .x86_64, .os_tag = .linux },
        .{ .cpu_arch = .aarch64, .os_tag = .linux },
    };
    for (consumer_targets) |query| {
        const cross_target = b.resolveTargetQuery(query);
        const cross_mod = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = cross_target,
            .optimize = optimize,
        });
        const consumer_mod = b.createModule(.{
            .root_source_file = b.path("tests/consumer_check.zig"),
            .target = cross_target,
            .optimize = optimize,
            .imports = &.{.{ .name = "sys", .module = cross_mod }},
        });
        const artifact = b.addTest(.{ .root_module = consumer_mod, .test_runner = runner });
        check_step.dependOn(&artifact.step);
    }
}
