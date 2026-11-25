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

    // The only exported module. Everything below is developer-only: returning
    // early for a consumer keeps testingx and the docs steps out of its fetch
    // graph.
    const mod = b.addModule("stdx", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (!developmentMode(b)) return;

    // testingx provides the test runner and the bench engine. It is lazy
    // because only the root build uses it; a consumer never fetches it. On the
    // first configure pass it is not fetched yet, `lazyDependency` returns
    // null, and the build runner fetches it and reruns this script.
    const testingx_dep = b.lazyDependency("testingx", .{ .target = target });
    const test_runner: ?std.Build.Step.Compile.TestRunner = if (testingx_dep) |dep|
        .{ .path = dep.path("src/runner.zig"), .mode = .simple }
    else
        null;

    // LLVM, so the Debug suite exercises the same vector kernels the release
    // builds get. The self-hosted x86-64 backend cannot assemble them.
    const mod_tests = b.addTest(.{
        .root_module = mod,
        .test_runner = test_runner,
        .use_llvm = true,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);
    // Only the module suite takes runner flags: a filter that matches none of
    // the examples' tests would fail that binary.
    run_mod_tests.addPassthruArgs();

    const test_step = b.step("test", "Run stdx tests");
    test_step.dependOn(&run_mod_tests.step);

    // The guide's examples (docs/examples) are real programs against the
    // public module, tested with everything else.
    const examples_mod = b.createModule(.{
        .root_source_file = b.path("docs/examples/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "stdx", .module = mod }},
    });
    const example_tests = b.addTest(.{
        .root_module = examples_mod,
        .test_runner = test_runner,
        .use_llvm = true,
    });
    const run_example_tests = b.addRunArtifact(example_tests);
    test_step.dependOn(&run_example_tests.step);

    // Fuzzing needs the built-in runner: testingx's main rejects fuzz mode
    // because the fuzzer speaks a private protocol. `just fuzz` drives this.
    const fuzz_tests = b.addTest(.{ .root_module = mod, .use_llvm = true });
    const run_fuzz_tests = b.addRunArtifact(fuzz_tests);
    run_fuzz_tests.has_side_effects = true;
    const fuzz_step = b.step("fuzz", "Fuzz the module (built-in test runner)");
    fuzz_step.dependOn(&run_fuzz_tests.step);

    if (testingx_dep) |testingx_dependency| {
        const run_bench = addBench(b, testingx_dependency, .{
            .module = testingx_dependency.module("testingx"),
            .root_source_file = b.path("src/bench.zig"),
            .imports = &.{.{ .name = "stdx", .module = mod }},
            .target = target,
        });
        run_bench.addPassthruArgs();

        const bench_step = b.step("bench", "Run stdx benchmarks");
        bench_step.dependOn(&run_bench.step);
    }
}
