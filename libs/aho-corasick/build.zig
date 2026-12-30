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

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The only exported module. Everything below is developer-only: returning
    // early for a consumer keeps testingx out of its fetch graph.
    const mod = b.addModule("aho-corasick", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });


    // testingx provides the test runner. It is lazy because only the root
    // build uses it; a consumer never fetches it. If it is not fetched yet,
    // `dependencyLazy` returns an error, the build runner fetches it, and this
    // script runs again.
    if (!(try developmentMode(b))) return;

    const testingx_dep = try b.dependencyLazy("testingx", .{ .target = target });
    const test_runner: std.Build.Step.Compile.TestRunner = .{
        .path = testingx_dep.path("src/runner.zig"),
        .mode = .simple,
    };

    const test_step = b.step("test", "Run the unit tests and the fuzz comparison");

    const mod_tests = b.addTest(.{ .root_module = mod, .test_runner = test_runner });
    const run_mod_tests = b.addRunArtifact(mod_tests);
    run_mod_tests.addPassthruArgs();
    test_step.dependOn(&run_mod_tests.step);

    // The fuzz test imports the public module, so it sees the same API a
    // consumer does.
    const fuzz_mod = b.createModule(.{
        .root_source_file = b.path("test/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "aho-corasick", .module = mod }},
    });
    const fuzz_tests = b.addTest(.{ .root_module = fuzz_mod, .test_runner = test_runner });
    const run_fuzz = b.addRunArtifact(fuzz_tests);
    run_fuzz.addPassthruArgs();
    test_step.dependOn(&run_fuzz.step);

    // The guide's examples are tests, so a page cannot show code that does
    // not build.
    const guide_mod = b.createModule(.{
        .root_source_file = b.path("docs/examples/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "aho-corasick", .module = mod }},
    });
    const guide_tests = b.addTest(.{ .root_module = guide_mod, .test_runner = test_runner });
    const run_guide = b.addRunArtifact(guide_tests);
    run_guide.addPassthruArgs();
    test_step.dependOn(&run_guide.step);

    // The example program. It uses the runtime automaton because the patterns
    // are read from a file.
    const scan = b.addExecutable(.{
        .name = "scan",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/scan.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "aho-corasick", .module = mod }},
        }),
    });
    b.installArtifact(scan);
    const examples_step = b.step("examples", "Build the example programs");
    examples_step.dependOn(b.getInstallStep());

    // The benchmark suite. testingx's engine builds it fast by default.
    {
        const bench_lib = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = .fast,
        });
        const run_bench = addBench(b, testingx_dep, .{
            .module = testingx_dep.module("testingx"),
            .root_source_file = b.path("src/bench.zig"),
            .target = target,
            .imports = &.{.{ .name = "aho-corasick", .module = bench_lib }},
        });
        run_bench.addPassthruArgs();
        const bench_step = b.step("bench", "Run benchmarks");
        bench_step.dependOn(&run_bench.step);
    }
}
