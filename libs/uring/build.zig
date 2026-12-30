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

    const mod = b.addModule("uring", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (!(try developmentMode(b))) return;

    const tests = b.addTest(.{ .root_module = mod });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run the tests");
    test_step.dependOn(&run_tests.step);

    const package = if (comptime @hasField(std.Build, "package")) b.package else b;
    if (package.pkg_hash.len == 0) {
        if ((b.dependencyLazy("testingx", .{ .target = target }) catch null)) |bench_dep| {
            const run_bench = addBench(b, bench_dep, .{
                .name = "uring-bench",
                .module = bench_dep.module("testingx"),
                .root_source_file = b.path("bench/loop.zig"),
                .target = target,
                .imports = &.{.{ .name = "uring", .module = mod }},
            });
            run_bench.addPassthruArgs();
            const bench_step = b.step("bench", "Compare the loop against the hand-written one");
            bench_step.dependOn(&run_bench.step);
        }
    }
}
