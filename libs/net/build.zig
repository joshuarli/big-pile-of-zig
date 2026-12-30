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

    addSimulatedTests(b, target, optimize, zio.module("zio"), net, runner, filter, test_step, check_step);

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

/// The runtime on Marionette's simulated network, once with this package's own
/// sources and once with a planted defect that the same checks must catch.
fn addSimulatedTests(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    zio: *std.Build.Module,
    net: *std.Build.Module,
    runner: std.Build.Step.Compile.TestRunner,
    filter: ?[]const u8,
    test_step: *std.Build.Step,
    check_step: *std.Build.Step,
) void {
    const simulator = b.dependency("testingx", .{ .target = target, .optimize = optimize });

    const plant = b.addRunArtifact(b.addExecutable(.{
        .name = "apply-patch",
        .root_module = b.createModule(.{
            .root_source_file = simulator.path("marionette/apply_patch.zig"),
            .target = b.graph.host,
        }),
    }));
    plant.addFileArg(b.path("src/runtime.zig"));
    plant.addFileArg(b.path("tests/defects/late-connection-leaks.patch"));

    const defective = b.addWriteFiles();
    _ = defective.addCopyDirectory(b.path("src"), "", .{ .exclude_extensions = &.{"runtime.zig"} });
    _ = defective.addCopyFile(plant.addOutputFileArg("runtime.zig"), "runtime.zig");
    const defective_net = b.createModule(.{
        .root_source_file = defective.getDirectory().path(b, "root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "zio", .module = zio }},
    });

    for ([_]bool{ false, true }) |planted| {
        const options = b.addOptions();
        options.addOption(bool, "planted", planted);
        const mod = b.createModule(.{
            .root_source_file = b.path("tests/simulated_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "net", .module = if (planted) defective_net else net },
                .{ .name = "marionette", .module = simulator.module("marionette") },
            },
        });
        mod.addOptions("options", options);
        const tests = b.addTest(.{
            .name = if (planted) "simulated-defect" else "simulated",
            .root_module = mod,
            .test_runner = runner,
        });
        check_step.dependOn(&tests.step);
        const run = b.addRunArtifact(tests);
        if (filter) |value| run.addArgs(&.{ "--filter", value });
        test_step.dependOn(&run.step);
    }
}
