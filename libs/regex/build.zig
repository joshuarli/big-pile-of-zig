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

    const donor = spectraModule(b, target, optimize, "spectra.zig");
    const mod = b.addModule("regex", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "spectra", .module = donor }},
    });

    if (!(try developmentMode(b))) return;
    const testingx = (b.dependencyLazy("testingx", .{ .target = target }) catch null) orelse return;
    const runner: std.Build.Step.Compile.TestRunner = .{
        .path = testingx.path("src/runner.zig"),
        .mode = .simple,
    };
    const test_step = b.step("test", "Run the regex unit and XSH contract tests");
    const tests = b.addTest(.{
        .root_module = mod,
        .test_runner = runner,
    });
    const run_tests = b.addRunArtifact(tests);
    run_tests.setCwd(b.path("../.."));
    test_step.dependOn(&run_tests.step);

    const shakedown = (b.dependencyLazy("shakedown", .{ .target = target, .optimize = optimize }) catch null) orelse return;
    const fuzz_step = b.step("fuzz", "Run the fuzz targets over their seeds");
    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "regex", .module = mod }},
    }) });
    fuzz_step.dependOn(&b.addRunArtifact(fuzz_tests).step);
    const donor_fuzz = spectraModule(b, target, optimize, "fuzz.zig");
    donor_fuzz.addAnonymousImport("shakedown", .{
        .root_source_file = b.path("test/property.zig"),
        .imports = &.{.{ .name = "shakedown", .module = shakedown.module("shakedown") }},
    });
    const teddy_job = b.addOptions();
    teddy_job.addOption(bool, "require_avx2", false);
    donor_fuzz.addOptions("teddy_job", teddy_job);
    fuzz_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = donor_fuzz })).step);
}

/// The donated engine and its three pinned Zig dependencies, wired with local
/// paths only. The CPU-specific kernels are separate modules so their features
/// do not leak into the engine's baseline module.
fn spectraModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, root: []const u8) *std.Build.Module {
    const aegis = b.createModule(.{
        .root_source_file = b.path("deps/aegis/src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const xenoglyph = b.createModule(.{
        .root_source_file = b.path("deps/xenoglyph/src/xenoglyph.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "aegis", .module = aegis }},
    });
    const ladar = b.createModule(.{
        .root_source_file = b.path("deps/ladar/src/cpu.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "aegis", .module = aegis }},
    });
    const teddy = b.createModule(.{
        .root_source_file = b.path("donor/src/kernels/teddy.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "aegis", .module = aegis }},
    });

    const Kernel = struct {
        name: []const u8,
        source: []const u8,
        features: std.Target.Cpu.Feature.Set,
    };
    const kernels: []const Kernel = switch (target.result.cpu.arch) {
        .aarch64 => comptime &.{
            .{ .name = "kernels_arm_neon", .source = "arm_neon", .features = std.Target.aarch64.featureSet(&.{.neon}) },
        },
        .x86_64 => comptime &.{
            .{ .name = "kernels_x86_ssse3", .source = "x86_ssse3", .features = std.Target.x86.featureSet(&.{.ssse3}) },
            .{ .name = "kernels_x86_avx2", .source = "x86_avx2", .features = std.Target.x86.featureSet(&.{.avx2}) },
        },
        else => &.{},
    };

    var imports: [8]std.Build.Module.Import = undefined;
    var count: usize = 0;
    imports[count] = .{ .name = "aegis", .module = aegis };
    count += 1;
    imports[count] = .{ .name = "xenoglyph", .module = xenoglyph };
    count += 1;
    imports[count] = .{ .name = "ladar", .module = ladar };
    count += 1;
    imports[count] = .{ .name = "kernels_teddy", .module = teddy };
    count += 1;
    for (kernels) |kernel| {
        var query = std.Target.Query.fromTarget(&target.result);
        query.cpu_features_sub.removeFeatureSet(kernel.features);
        query.cpu_features_add.addFeatureSet(kernel.features);
        const module = b.createModule(.{
            .root_source_file = b.path(b.fmt("donor/src/kernels/{s}.zig", .{kernel.source})),
            .target = b.resolveTargetQuery(query),
            .optimize = optimize,
            .imports = &.{.{ .name = "kernels_teddy", .module = teddy }},
        });
        imports[count] = .{ .name = kernel.name, .module = module };
        count += 1;
    }
    return b.createModule(.{
        .root_source_file = b.path(b.fmt("donor/src/{s}", .{root})),
        .target = target,
        .optimize = optimize,
        .imports = imports[0..count],
    });
}
