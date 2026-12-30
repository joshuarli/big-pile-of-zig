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

    // The one exported module. Everything below is a developer step, so a
    // consumer's fetch graph stops at this module.
    const mod = b.addModule("sigv4", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (!(try developmentMode(b))) return;

    // testingx provides the test runner. It is lazy because only the root
    // build uses it; a consumer never fetches it. On the first configure pass
    // it is not fetched yet, `dependencyLazy` returns null, and the build
    // runner fetches it and reruns this script.
    const testingx_dep = b.dependencyLazy("testingx", .{ .target = target }) catch null;
    const test_runner: ?std.Build.Step.Compile.TestRunner = if (testingx_dep) |dep|
        .{ .path = dep.path("src/runner.zig"), .mode = .simple }
    else
        null;

    const test_step = b.step("test", "Run the unit tests, the AWS suite, and the README example");

    const mod_tests = b.addTest(.{
        .root_module = mod,
        .test_runner = test_runner,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);
    run_mod_tests.addPassthruArgs();
    test_step.dependOn(&run_mod_tests.step);

    // The AWS signing test suite and the reference vectors are read from disk
    // at run time, so the runner's working directory is the build root.
    const suite_mod = b.createModule(.{
        .root_source_file = b.path("test/suite.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "sigv4", .module = mod }},
    });
    const suite_tests = b.addTest(.{
        .root_module = suite_mod,
        .test_runner = test_runner,
    });
    const run_suite_tests = b.addRunArtifact(suite_tests);
    run_suite_tests.setCwd(b.path("."));
    // The run reads every fixture under its roots, which the build graph
    // cannot see, so a cached result would hide a new or changed case.
    run_suite_tests.has_side_effects = true;
    test_step.dependOn(&run_suite_tests.step);

    // The README's example and the public-surface checks are compiled against
    // the module with everything else, so the README cannot show code that
    // does not build.
    const examples_mod = b.createModule(.{
        .root_source_file = b.path("test/examples.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "sigv4", .module = mod }},
    });
    const example_tests = b.addTest(.{
        .root_module = examples_mod,
        .test_runner = test_runner,
    });
    const run_example_tests = b.addRunArtifact(example_tests);
    test_step.dependOn(&run_example_tests.step);

    // The guide's examples: the code docs/content shows, compiled against the
    // public module so a guide page cannot show code that does not build.
    const guide_mod = b.createModule(.{
        .root_source_file = b.path("docs/examples/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "sigv4", .module = mod }},
    });
    const guide_tests = b.addTest(.{
        .root_module = guide_mod,
        .test_runner = test_runner,
    });
    const run_guide_tests = b.addRunArtifact(guide_tests);
    test_step.dependOn(&run_guide_tests.step);

    // Benchmarks. testingx owns the runner; `just bench` drives this step.
    if (testingx_dep) |testingx| {
        const bench_mod = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = .fast,
        });
        const suite = b.createModule(.{
            .root_source_file = b.path("src/bench.zig"),
            .target = target,
            .optimize = .fast,
            .imports = &.{
                .{ .name = "sigv4", .module = bench_mod },
                .{ .name = "testingx", .module = testingx.module("testingx") },
            },
        });
        const bench = b.addExecutable(.{
            .name = "bench-sigv4",
            .root_module = b.createModule(.{
                .root_source_file = testingx.path("src/bench_main.zig"),
                .target = target,
                .optimize = .fast,
                .imports = &.{
                    .{ .name = "bench_root", .module = suite },
                    .{ .name = "testingx", .module = testingx.module("testingx") },
                },
            }),
        });
        const run_bench = b.addRunArtifact(bench);
        run_bench.addPassthruArgs();
        const bench_step = b.step("bench", "Run sigv4 benchmarks");
        bench_step.dependOn(&run_bench.step);
    }

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "sigv4", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
