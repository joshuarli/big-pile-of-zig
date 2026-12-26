const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("yaml", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_step = b.step("test", "Run the yaml unit, spec, security and suite tests");

    const unit = addTest(b, test_step, .{
        .root_module = mod,
        .use_llvm = true,
    });
    b.step("fuzz", "Run the unit tests that hold the fuzz targets").dependOn(unit);

    for ([_][]const u8{ "examples/all.zig", "test/main.zig", "test/spec.zig", "test/security/security_test.zig", "test/xsh_contract.zig", "test/xsh_policy.zig" }) |root_file| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(root_file),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "yaml", .module = mod }},
        });
        _ = addTest(b, test_step, .{ .root_module = test_mod, .use_llvm = true });
    }

    const suite_mod = b.createModule(.{
        .root_source_file = b.path("test/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "yaml", .module = mod }},
    });
    const suite_exe = b.addExecutable(.{ .name = "yaml-suite", .root_module = suite_mod });

    const spec_mod = b.createModule(.{
        .root_source_file = b.path("test/spec.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "yaml", .module = mod }},
    });
    const spec_exe = b.addExecutable(.{ .name = "yaml-spec", .root_module = spec_mod });

    const spec_run = b.addRunArtifact(spec_exe);
    spec_run.setCwd(b.path("."));
    spec_run.addDirectoryArg(b.path("test/spec"));
    spec_run.addFileArg(b.path("test/spec/yaml-1.2.2.md"));
    spec_run.addArg("check");
    spec_run.has_side_effects = true;
    test_step.dependOn(&spec_run.step);

    const suite = b.step("suite", "Run the yaml-test-suite with its empty skip list");
    const fetch = b.addSystemCommand(&.{"sh"});
    fetch.addFileArg(b.path("scripts/fetch-suite.sh"));
    fetch.setCwd(b.path("."));
    fetch.has_side_effects = true;
    suite.dependOn(&fetch.step);

    const suite_run = b.addRunArtifact(suite_exe);
    suite_run.setCwd(b.path("."));
    suite_run.addDirectoryArg(b.path("../../.work/tmp/yaml-suite/data"));
    suite_run.addArg("--skip");
    suite_run.addFileArg(b.path("test/suite-skip.txt"));
    suite_run.addArg("check");
    suite_run.has_side_effects = true;
    suite.dependOn(&suite_run.step);
}

fn addTest(b: *std.Build, step: *std.Build.Step, options: std.Build.TestOptions) *std.Build.Step {
    const run = b.addRunArtifact(b.addTest(options));
    run.setCwd(b.path("."));
    step.dependOn(&run.step);
    return &run.step;
}
