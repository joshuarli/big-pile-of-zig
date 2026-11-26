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

    addTest(b, test_step, .{
        .root_module = mod,
        .use_llvm = true,
    });

    for ([_][]const u8{ "examples/all.zig", "test/main.zig", "test/spec.zig", "test/security/security_test.zig" }) |root_file| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(root_file),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "yaml", .module = mod }},
        });
        addTest(b, test_step, .{ .root_module = test_mod, .use_llvm = true });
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

    if (b.lazyDependency("yaml_test_suite", .{})) |suite_data| {
        const suite_run = b.addRunArtifact(suite_exe);
        suite_run.setCwd(b.path("."));
        suite_run.addDirectoryArg(suite_data.path("."));
        suite_run.addArg("--skip");
        suite_run.addFileArg(b.path("test/suite-skip.txt"));
        suite_run.addArg("check");
        suite_run.has_side_effects = true;
        test_step.dependOn(&suite_run.step);

        const verbose = b.step("suite", "Run the yaml-test-suite with its empty skip list");
        const verbose_run = b.addRunArtifact(suite_exe);
        verbose_run.setCwd(b.path("."));
        verbose_run.addDirectoryArg(suite_data.path("."));
        verbose_run.addArg("--skip");
        verbose_run.addFileArg(b.path("test/suite-skip.txt"));
        verbose_run.addArg("check");
        verbose_run.addPassthruArgs();
        verbose_run.has_side_effects = true;
        verbose.dependOn(&verbose_run.step);
    } else {
        const missing = b.step("suite", "Run the yaml-test-suite with its empty skip list");
        missing.dependOn(&b.addFail("yaml-test-suite data is not available").step);
    }
}

fn addTest(b: *std.Build, step: *std.Build.Step, options: std.Build.TestOptions) void {
    const run = b.addRunArtifact(b.addTest(options));
    run.setCwd(b.path("."));
    step.dependOn(&run.step);
}
