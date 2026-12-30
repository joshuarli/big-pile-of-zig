const std = @import("std");

fn developmentMode(b: *std.Build) bool {
    if (comptime @hasDecl(std.Build, "root")) b.dependOnFileMetadata(b.path(".development"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    build_root.access(b.graph.io, ".development", .{}) catch return false;
    return true;
}

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("posix-regex", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const musl = b.path("vendor/musl-regex");
    mod.addIncludePath(musl);
    mod.addIncludePath(b.path("include"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    const flags = [_][]const u8{
        "-std=c11",
        "-O2",
        "-nostdinc",
        "-include",
        try build_root.joinString(b.allocator, "vendor/musl-regex/shim.h"),
        // Zig's fuzzer can't read the coverage that Clang records, so a fuzz
        // build follows the Zig code alone. Other builds record none.
        "-fno-sanitize-coverage=edge,inline-8bit-counters,trace-cmp,trace-pc-guard,pc-table",
    };
    for ([_][]const u8{ "regcomp.c", "regexec.c", "regerror.c", "tre-mem.c", "locale.c" }) |source| {
        mod.addCSourceFile(.{
            .file = musl.path(b, source),
            .flags = &flags,
        });
    }

    if (!developmentMode(b)) return;
    const testingx = b.lazyDependency("testingx", .{ .target = target });
    const runner: ?std.Build.Step.Compile.TestRunner = if (testingx) |dep|
        .{ .path = dep.path("src/runner.zig"), .mode = .simple }
    else
        null;

    const test_step = b.step("test", "Run musl BRE and ERE tests and XSH contract cases");
    const tests = b.addTest(.{ .root_module = mod, .test_runner = runner });
    const run_tests = b.addRunArtifact(tests);
    run_tests.setCwd(b.path("../.."));
    test_step.dependOn(&run_tests.step);

    const contract_mod = b.createModule(.{
        .root_source_file = b.path("test/contract_cases.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "posix-regex", .module = mod }},
    });
    const contract_tests = b.addTest(.{ .root_module = contract_mod, .test_runner = runner });
    const run_contract = b.addRunArtifact(contract_tests);
    run_contract.setCwd(b.path("../.."));
    test_step.dependOn(&run_contract.step);

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "posix-regex", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
