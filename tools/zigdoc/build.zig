const std = @import("std");
const ziglint = @import("ziglint");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const options = b.addOptions();
    options.addOption([]const u8, "zig_exe", b.graph.zig_exe);
    // `-Dstrip`: no debug info, as the release workflow ships it. It also makes
    // the Mach-O build reproducible: the debug map carries each object file's
    // mtime, and the linker writes it into the binary.
    const strip = b.option(bool, "strip", "Omit debug info (the release build)");

    const exe = b.addExecutable(.{
        .name = "zigdoc",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
        }),
    });
    exe.root_module.addOptions("build_options", options);

    b.installArtifact(exe);

    // Keep the command reference explicit so installs only install the binary.
    const reference_run = b.addRunArtifact(exe);
    reference_run.addArg("--help");
    const help_output = reference_run.captureStdOut(.{});

    const gen_reference = b.addExecutable(.{
        .name = "gen_reference",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build_reference.zig"),
            .target = target,
            .optimize = .fast,
        }),
    });

    const run_gen = b.addRunArtifact(gen_reference);
    run_gen.addFileArg(help_output);
    const reference_file = run_gen.addOutputFileArg("reference.md");

    const update_reference = b.addUpdateSourceFiles();
    update_reference.addCopyFileToSource(reference_file, "docs/content/reference.md");

    const reference_step = b.step("reference", "Regenerate docs/content/reference.md, the command reference page");
    reference_step.dependOn(&update_reference.step);

    const run_step = b.step("run", "Run the app");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());

    run_cmd.addPassthruArgs();

    const exe_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe_tests.root_module.addOptions("build_options", options);

    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_exe_tests.step);

    // End to end: each test builds a throwaway project with a WriteFile root,
    // an Options root, and a run-step root, then reads it back the way the
    // command does. The fixture is in src/testdata/e2e/.
    const collect_test = b.addExecutable(.{
        .name = "test_collect",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/test_collect.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_collect_test = b.addRunArtifact(collect_test);
    run_collect_test.addArg(b.graph.zig_exe);
    run_collect_test.setCwd(b.path("."));
    test_step.dependOn(&run_collect_test.step);

    const cli_test = b.addExecutable(.{
        .name = "test_cli",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/test_cli.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_cli_test = b.addRunArtifact(cli_test);
    run_cli_test.setCwd(b.path("."));
    run_cli_test.addArtifactArg(exe);
    run_cli_test.setEnvironmentVariable("ZIGDOC_ZIG", b.graph.zig_exe);
    test_step.dependOn(&run_cli_test.step);

    const fmt_step = b.step("fmt", "Check code formatting");
    const fmt_check = b.addFmt(.{
        .paths = &.{ b.path("src"), b.path("build.zig"), b.path("build.zig.zon"), b.path("build_reference.zig") },
        .check = true,
    });
    fmt_step.dependOn(&fmt_check.step);

    const lint_step = b.step("lint", "Run ziglint");
    const ziglint_dep = b.dependency("ziglint", .{ .optimize = .fast });
    lint_step.dependOn(ziglint.addLint(
        b,
        ziglint_dep,
        &.{ b.path("src"), b.path("build.zig"), b.path("build_reference.zig") },
    ));
    test_step.dependOn(lint_step);
}
