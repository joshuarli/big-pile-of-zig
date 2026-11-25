const std = @import("std");

fn developmentMode(b: *std.Build) bool {
    b.root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => std.debug.panic("cannot inspect development marker: {t}", .{err}),
    };
    return true;
}

const BenchOptions = struct {
    name: []const u8 = "bench",
    module: *std.Build.Module,
    root_source_file: std.Build.LazyPath,
    imports: []const std.Build.Module.Import = &.{},
    target: ?std.Build.ResolvedTarget = null,
};

fn addBench(b: *std.Build, testingx_dep: *std.Build.Dependency, options: BenchOptions) *std.Build.Step.Run {
    const target = options.target orelse b.graph.host;
    const suite_module = b.createModule(.{
        .root_source_file = options.root_source_file,
        .target = target,
        .optimize = .fast,
        .imports = options.imports,
    });
    suite_module.addImport("testingx", options.module);
    const exe = b.addExecutable(.{
        .name = options.name,
        .root_module = b.createModule(.{
            .root_source_file = testingx_dep.path("src/bench_main.zig"),
            .target = target,
            .optimize = .fast,
        }),
    });
    exe.root_module.addImport("testingx", options.module);
    exe.root_module.addImport("bench_root", suite_module);
    return b.addRunArtifact(exe);
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The one exported module. Everything below is a developer step, so a
    // consumer's fetch graph stops at this module.
    const mod = b.addModule("metrics", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });


    // testingx provides the test runner. It is lazy because only the root
    // build uses it; a consumer never fetches it. On the first configure pass
    // it is not fetched yet, `dependencyLazy` reports that it is needed, and
    // the build runner fetches it and reruns this script.
    if (!developmentMode(b)) return;

    const testingx_dep = b.dependencyLazy("testingx", .{ .target = target }) catch null;
    const test_runner: ?std.Build.Step.Compile.TestRunner = if (testingx_dep) |dep|
        .{ .path = dep.path("src/runner.zig"), .mode = .simple }
    else
        null;

    const test_step = b.step("test", "Run the unit tests and the guide's examples");

    const mod_tests = b.addTest(.{ .root_module = mod, .test_runner = test_runner });
    const run_mod_tests = b.addRunArtifact(mod_tests);
    run_mod_tests.addPassthruArgs();
    test_step.dependOn(&run_mod_tests.step);

    // The golden documents and the runtime door's error paths. The archive is
    // embedded at compile time, so the case data is a file a person can read
    // and a diff shows bytes. It needs testingx for the fixture reader, so it
    // waits for the fetch like the runner does: on the first configure pass the
    // dependency is null, the runner fetches it, and this script runs again.
    if (testingx_dep) |dep| {
        const golden_mod = b.createModule(.{
            .root_source_file = b.path("test/golden.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "metrics", .module = mod },
                .{ .name = "testingx", .module = dep.module("testingx") },
            },
        });
        const golden_tests = b.addTest(.{ .root_module = golden_mod, .test_runner = test_runner });
        const run_golden_tests = b.addRunArtifact(golden_tests);
        test_step.dependOn(&run_golden_tests.step);
    }

    // The guide's examples are real programs against the public module, tested
    // with everything else so a guide page cannot show code that does not build.
    const examples_mod = b.createModule(.{
        .root_source_file = b.path("docs/examples/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "metrics", .module = mod }},
    });
    const example_tests = b.addTest(.{ .root_module = examples_mod, .test_runner = test_runner });
    const run_example_tests = b.addRunArtifact(example_tests);
    test_step.dependOn(&run_example_tests.step);

    // The oracle gate: a seeded corpus of documents, one file each and the set
    // as one txtar. It is a development program, not an installed one.
    addTool(b, mod, target, optimize, "corpus", "tools/corpus.zig");

    // testingx's addBench builds the suite as a ReleaseFast executable. While
    // the lazy dependency is unfetched `lazyImport` returns null and no bench
    // step is defined; the build runner fetches it and reruns this script.
    if (testingx_dep) |bench_dep| {
        const bench_step = b.step("bench", "Run the benchmarks (ReleaseFast)");
        const run_bench = addBench(b, bench_dep, .{
            .name = "bench",
            .module = bench_dep.module("testingx"),
            .root_source_file = b.path("bench/root.zig"),
            .imports = &.{.{ .name = "metrics", .module = mod }},
        });
        run_bench.addPassthruArgs();
        bench_step.dependOn(&run_bench.step);
    }
}

fn addTool(
    b: *std.Build,
    mod: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    name: []const u8,
    source: []const u8,
) void {
    const tool = b.addExecutable(.{
        .name = name,
        .root_module = b.createModule(.{
            .root_source_file = b.path(source),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "metrics", .module = mod }},
        }),
    });
    const run = b.addRunArtifact(tool);
    run.addPassthruArgs();
    b.step(name, b.fmt("Run tools/{s}.zig", .{name})).dependOn(&run.step);
}
