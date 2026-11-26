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
    const filter = b.option([]const u8, "filter", "Run only tests whose name matches this substring");

    const zio = b.dependency("zio", .{ .target = target, .optimize = optimize });
    const net = b.addModule("net", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zio", .module = zio.module("zio") }},
    });

    if (!(try developmentMode(b))) return;

    const testingx = b.dependency("testingx", .{});
    const runner: std.Build.Step.Compile.TestRunner = .{
        .path = testingx.path("src/runner.zig"),
        .mode = .simple,
    };
    const test_step = b.step("test", "Run the bounded network runtime tests");
    const check_step = b.step("check", "Compile the bounded network runtime tests");

    for ([_][]const u8{
        "src/root.zig",
        "tests/bounded_test.zig",
        "tests/dns_test.zig",
        "tests/runtime_test.zig",
    }) |file| {
        const mod = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "net", .module = net }},
        });
        const tests = b.addTest(.{ .root_module = mod, .test_runner = runner });
        check_step.dependOn(&tests.step);
        const run = b.addRunArtifact(tests);
        run.setCwd(b.path("."));
        if (filter) |value| run.addArgs(&.{ "--filter", value });
        test_step.dependOn(&run.step);
    }

    const contract_mod = b.createModule(.{
        .root_source_file = b.path("tests/xsh_contract.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "net", .module = net }},
    });
    const contract_tests = b.addTest(.{ .root_module = contract_mod, .test_runner = runner });
    check_step.dependOn(&contract_tests.step);
    const contract_run = b.addRunArtifact(contract_tests);
    contract_run.setCwd(b.path("../.."));
    contract_run.has_side_effects = true;
    if (filter) |value| contract_run.addArgs(&.{ "--filter", value });
    test_step.dependOn(&contract_run.step);
}
