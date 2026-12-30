const std = @import("std");
const Build = std.Build;

const crypto_libs = @import("src/build/crypto_libs.zig");
const translate_c = @import("src/build/translate_c.zig");

const CryptoBackend = enum { auto, native, openssl, @"aws-lc", boringssl };

pub fn build(b: *Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const crypto_backend = b.option(
        CryptoBackend,
        "crypto",
        "Crypto backend: native (default), auto, openssl, aws-lc, or boringssl; " ++
            "auto detects the libcrypto headers",
    ) orelse .native;
    const native_crypto = crypto_backend == .native;
    const approved_only = b.option(
        bool,
        "crypto-approved-only",
        "Negotiate only approved algorithms: AES-GCM cipher suites, P-256/P-384 " ++
            "groups, and the corresponding signature schemes. This is an " ++
            "algorithm policy, not a FIPS 140-3 validation claim.",
    ) orelse false;

    const build_options = b.addOptions();
    build_options.addOption(CryptoBackend, "crypto", crypto_backend);
    build_options.addOption(bool, "crypto_approved_only", approved_only);

    const libs_backend: crypto_libs.Backend = switch (crypto_backend) {
        .auto => .auto,
        .native => .auto, // unused: native links no libcrypto.
        .openssl => .openssl,
        .@"aws-lc" => .@"aws-lc",
        .boringssl => .boringssl,
    };
    const c_libs: ?crypto_libs.Libraries = if (native_crypto)
        null
    else
        crypto_libs.resolveFor(b, libs_backend);

    const mod = b.addModule("crypto", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    mod.addOptions("build_options", build_options);
    const aarch64_linux = target.result.cpu.arch == .aarch64 and target.result.os.tag == .linux;
    const chacha_armv8 = aarch64_linux and
        std.Target.aarch64.featureSetHas(target.result.cpu.features, .neon);
    if (native_crypto and aarch64_linux) mod.addAssemblyFile(b.path("src/aes_gcm_armv8.S"));
    if (native_crypto and chacha_armv8) mod.addAssemblyFile(b.path("src/chacha20_poly1305_armv8.S"));
    if (!native_crypto) {
        mod.link_libc = true;
        mod.linkSystemLibrary(c_libs.?.crypto, .{});
    }

    const c_modules: ?translate_c.Modules = if (native_crypto)
        null
    else
        translate_c.addModules(b, .{
            .target = target,
            .optimize = optimize,
            .libs = c_libs.?,
        });
    if (c_modules) |modules| mod.addImport("openssl_c", modules.openssl_c);

    if (comptime @hasDecl(std.Build, "root")) b.dependOnFileMetadata(b.path(".development"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    build_root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };

    // testingx supplies the plain-text test runner and the bench engine. It
    // stays lazy so a consumer never fetches it; the first configure pass
    // returns null and the build runner fetches the package and reruns.
    const testingx_dep = b.dependencyLazy("testingx", .{ .target = target }) catch null;
    const test_runner: ?Build.Step.Compile.TestRunner = if (testingx_dep) |dep|
        .{ .path = dep.path("src/runner.zig"), .mode = .simple }
    else
        null;

    const test_mod = b.createModule(.{
        .root_source_file = b.path("src/test.zig"),
        .target = target,
        .optimize = optimize,
    });
    test_mod.addOptions("build_options", build_options);
    // Native differential tests run in every backend lane.
    if (aarch64_linux) test_mod.addAssemblyFile(b.path("src/aes_gcm_armv8.S"));
    if (chacha_armv8) test_mod.addAssemblyFile(b.path("src/chacha20_poly1305_armv8.S"));
    if (!native_crypto) {
        test_mod.link_libc = true;
        test_mod.linkSystemLibrary(c_libs.?.crypto, .{});
    }
    if (c_modules) |modules| test_mod.addImport("openssl_c", modules.openssl_c);

    const fixtures_mod = b.createModule(.{
        .root_source_file = b.path("src/fixtures.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (testingx_dep) |dep| fixtures_mod.addImport("testingx", dep.module("testingx"));
    test_mod.addImport("fixtures", fixtures_mod);

    const unit_tests = b.addTest(.{
        .root_module = test_mod,
        .test_runner = test_runner,
    });
    const run_unit_tests = b.addRunArtifact(unit_tests);
    run_unit_tests.addPassthruArgs();
    b.step("test", "Run provider tests").dependOn(&run_unit_tests.step);

    // Fuzzing uses the built-in runner: testingx's main rejects fuzz mode.
    const fuzz_tests = b.addTest(.{ .root_module = test_mod });
    const run_fuzz_tests = b.addRunArtifact(fuzz_tests);
    run_fuzz_tests.has_side_effects = true;
    b.step("fuzz", "Fuzz the native key loaders (built-in runner)").dependOn(&run_fuzz_tests.step);

    if (testingx_dep) |testingx_dependency| {
        // The bench suite gets its own ReleaseFast module. The exported module
        // follows -Doptimize, so reusing it would measure a Debug build.
        const bench_mod = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = .fast,
        });
        bench_mod.addOptions("build_options", build_options);
        if (native_crypto and aarch64_linux) bench_mod.addAssemblyFile(b.path("src/aes_gcm_armv8.S"));
        if (native_crypto and chacha_armv8) bench_mod.addAssemblyFile(b.path("src/chacha20_poly1305_armv8.S"));
        if (!native_crypto) {
            bench_mod.link_libc = true;
            bench_mod.linkSystemLibrary(c_libs.?.crypto, .{});
        }
        if (c_modules) |modules| bench_mod.addImport("openssl_c", modules.openssl_c);

        const run_bench = addBench(b, testingx_dependency, .{
            .module = testingx_dependency.module("testingx"),
            .root_source_file = b.path("src/bench.zig"),
            .imports = &.{.{ .name = "crypto", .module = bench_mod }},
            .target = target,
        });
        run_bench.addPassthruArgs();
        b.step("bench", "Run crypto benchmarks").dependOn(&run_bench.step);
    }
}

const BenchOptions = struct {
    name: []const u8 = "crypto-bench",
    module: *Build.Module,
    root_source_file: Build.LazyPath,
    imports: []const Build.Module.Import = &.{},
    target: ?Build.ResolvedTarget = null,
};

fn addBenchExe(b: *Build, testingx_dep: *Build.Dependency, options: BenchOptions) *Build.Step.Compile {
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
    return exe;
}

fn addBench(b: *Build, dep: *Build.Dependency, opts: BenchOptions) *Build.Step.Run {
    return b.addRunArtifact(addBenchExe(b, dep, opts));
}
