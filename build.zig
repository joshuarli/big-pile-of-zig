const std = @import("std");
const builtin = @import("builtin");
const catalog = @import("build/catalog.zig");
const qualification_receipt = @import("build/qualification_receipt.zig");

const CryptoBackend = enum { auto, native, openssl, @"aws-lc", boringssl };

/// How `fuzz` mutates. The build runner's own `--fuzz=N` exits 0 when a target
/// fails, so the lane takes its input count here (see build/fuzz_lane.zig).
const FuzzOptions = struct {
    runs: ?[]const u8,
    seed: u32,
    target: []const u8,
    hang_seconds: u32,
};

const Context = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    crypto: CryptoBackend,
    dependencies: std.StringHashMapUnmanaged(*std.Build.Dependency),
};

/// An absent revision is not passed on, so such builds stay one dependency.
fn zxshDependency(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, native_tests: bool, revision: ?[]const u8) *std.Build.Dependency {
    const known = revision orelse return b.dependency("zxsh", .{ .target = target, .optimize = optimize, .@"native-tests" = native_tests });
    return b.dependency("zxsh", .{ .target = target, .optimize = optimize, .@"native-tests" = native_tests, .@"source-revision" = known });
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const crypto = b.option(CryptoBackend, "crypto", "TLS crypto backend used by tls, quic, http and grpc") orelse .native;
    // The pure-Zig native backend is the production default. A libcrypto
    // family backend is a test oracle: it is available in the Debug test
    // profiles, but a production (release) build must not link one.
    if (crypto != .native and optimize != .debug) {
        std.debug.panic(
            "-Dcrypto={s} is a test-oracle backend; production profiles require the native backend",
            .{@tagName(crypto)},
        );
    }
    const module_filter = b.option([]const u8, "module", "Select one package and its own steps");

    const fuzz_options: FuzzOptions = .{
        .runs = b.option([]const u8, "fuzz-runs", "Mutate each fuzz target for N inputs (K, M and G suffixes); default: replay the seeds only"),
        .seed = b.option(u32, "fuzz-seed", "Seed of the fuzz mutations (default 0)") orelse 0,
        .target = b.option([]const u8, "fuzz-target", "Run only the fuzz-lane tests whose name contains this text") orelse "",
        .hang_seconds = b.option(u32, "fuzz-hang-seconds", "Fail a fuzz target that finishes no input for this long (default 60)") orelse 60,
    };

    if (module_filter) |name| {
        if (catalog.find(name) == null) {
            std.debug.panic("unknown module {s}; run ./zig build graph for valid names", .{name});
        }
    }

    var ctx = Context{
        .b = b,
        .target = target,
        .optimize = optimize,
        .crypto = crypto,
        .dependencies = .empty,
    };

    const check = b.step("check", "Fast offline gate: format, module boundaries, toolchain pin");
    const unit = b.step("test-unit", "Unit tests for all selected packages");
    const offline_unit = b.step("test-unit-offline", "Unit tests excluding the vendor suite that requires public DNS");
    const component = b.step("test-component", "Cross-module contract tests");
    const integration = b.step("test-integration", "Multi-module integration tests");
    const e2e = b.step("test-e2e", "End-to-end offline workflows");
    const xsh_contract = b.step("test-xsh-contract", "Replay recorded XSH contract cases");
    const lint = b.step("lint", "Lint maintained first-party sources with the locally built ziglint");
    const docs = b.step("docs", "Generate offline API documentation with local docgen and zigdoc");
    const bench = b.step("bench", "Run benchmarks for all selected packages");
    const fuzz = b.step("fuzz", "Build and run fuzz entry points for selected packages");
    const graph_step = b.step("graph", "Print the canonical module graph and dependency edges");
    const verify = b.step("verify", "Run every required offline lane and fail if one did not run");
    const export_step = b.step("export", "Copy production external consumer packages");
    const export_check = b.step("export-check", "Prove an isolated external consumer acquires only selected packages");
    const gate_step = b.step("gate", "Prove the M0 milestone with a standalone exported consumer");
    const gate_m1_step = b.step("gate-m1", "Prove the M1 milestone with standalone exported consumers");
    const gate_m2_step = b.step("gate-m2", "Prove the M2 milestone with a standalone exported consumer");
    const gate_m3_step = b.step("gate-m3", "Prove the M3 milestone with a standalone exported consumer");
    const gate_m4_step = b.step("gate-m4", "Prove the M4 milestone with a standalone exported remote runner");
    const gate_z0_step = b.step("gate-z0", "Build and run zxsh from its exported package closure outside the checkout");

    const export_run = b.addSystemCommand(&.{ "python3", "./scripts/export.py" });
    export_run.setCwd(b.path("."));
    export_step.dependOn(&export_run.step);

    const consumer_run = b.addSystemCommand(&.{"./scripts/consumer-check.sh"});
    consumer_run.setCwd(b.path("."));
    export_check.dependOn(&consumer_run.step);

    const gate_run = b.addSystemCommand(&.{ "./scripts/gate.sh", "M0" });
    gate_run.setCwd(b.path("."));
    gate_step.dependOn(&gate_run.step);

    const gate_m1_run = b.addSystemCommand(&.{ "./scripts/gate.sh", "M1" });
    gate_m1_run.setCwd(b.path("."));
    gate_m1_step.dependOn(&gate_m1_run.step);

    const gate_m2_run = b.addSystemCommand(&.{ "./scripts/gate.sh", "M2" });
    gate_m2_run.setCwd(b.path("."));
    gate_m2_step.dependOn(&gate_m2_run.step);
    const gate_m3_run = b.addSystemCommand(&.{ "./scripts/gate.sh", "M3" });
    gate_m3_run.setCwd(b.path("."));
    gate_m3_step.dependOn(&gate_m3_run.step);
    const gate_m4_run = b.addSystemCommand(&.{ "./scripts/gate.sh", "M4" });
    gate_m4_run.setCwd(b.path("."));
    gate_m4_step.dependOn(&gate_m4_run.step);
    const gate_z0_run = b.addSystemCommand(&.{ "./scripts/gate.sh", "Z0" });
    gate_z0_run.setCwd(b.path("."));
    gate_z0_step.dependOn(&gate_z0_run.step);

    const zxsh_native_tests = b.option(bool, "zxsh-native-tests", "Build zxsh with native verification fixture support") orelse false;
    const zxsh_revision = b.option([]const u8, "zxsh-source-revision", "Source revision that `zxsh --version` names: 40 lowercase hex digits");
    const zxsh_dep = zxshDependency(b, target, optimize, zxsh_native_tests, zxsh_revision);
    const zxsh_exe = zxsh_dep.artifact("zxsh");
    const zxsht_exe = zxsh_dep.artifact("zxsht");
    const test_helper_exe = zxsh_dep.artifact("xsh-test-helper");
    const zxsh_build = b.step("zxsh-build", "Install the zxsh interpreter, native test runner and test helper");
    zxsh_build.dependOn(&b.addInstallArtifact(zxsh_exe, .{}).step);
    zxsh_build.dependOn(&b.addInstallArtifact(zxsht_exe, .{}).step);
    zxsh_build.dependOn(&b.addInstallArtifact(test_helper_exe, .{}).step);

    const zxsh_endings = b.step("zxsh-endings", "Check how zxsh ends scripts against the model of XSH (-- --full for every set)");
    const endings_run = b.addSystemCommand(&.{ "python3", "-I", "scripts/zxsh-endings.py" });
    endings_run.setCwd(b.path("."));
    endings_run.addFileArg(zxsh_exe.getEmittedBin());
    endings_run.addPassthruArgs();
    zxsh_endings.dependOn(&endings_run.step);

    const experimental = b.step("zxsh-experimental", "Package Linux x86-64 musl ZXSH for opt-in fleet trials");
    const linux = b.resolveTargetQuery(std.Target.Query.parse(.{ .arch_os_abi = "x86_64-linux-musl" }) catch unreachable);
    const trial = zxshDependency(b, linux, .ReleaseSafe, false, zxsh_revision);
    const package = b.addSystemCommand(&.{ "python3", "-I", "scripts/zxsh-experimental.py", "pack", builtin.zig_version_string });
    package.setCwd(b.path("."));
    package.addArg("zig-out/experimental");
    inline for (.{ "zxsh", "zxsht", "xsh-test-helper" }) |name| {
        package.addFileArg(trial.artifact(name).getEmittedBin());
    }
    experimental.dependOn(&package.step);

    const zxsh_cross = b.step("zxsh-cross", "Cross-compile zxsh and its test tools for aarch64-linux-musl and x86_64-linux-musl");
    for ([_][]const u8{ "aarch64-linux-musl", "x86_64-linux-musl" }) |triple| {
        const query = std.Target.Query.parse(.{ .arch_os_abi = triple }) catch unreachable;
        const cross_dep = b.dependency("zxsh", .{ .target = b.resolveTargetQuery(query), .optimize = optimize });
        zxsh_cross.dependOn(&cross_dep.artifact("zxsh").step);
        zxsh_cross.dependOn(&cross_dep.artifact("zxsht").step);
        zxsh_cross.dependOn(&cross_dep.artifact("xsh-test-helper").step);
    }
    check.dependOn(zxsh_cross);

    const parity_step = b.step("zxsh-parity", "Compare zxsh with Rust XSH at the compatibility target on the selected cases");
    const parity_milestone = b.option([]const u8, "zxsh-milestone", "Require this ZXSH closing set and its witnesses in the native parity gate");
    const parity_command: []const []const u8 = &.{ "sh", "./scripts/zxsh-parity-gate.sh" };
    const parity_dep = zxshDependency(b, target, .ReleaseSafe, true, zxsh_revision);
    const parity_exe = parity_dep.artifact("zxsh");
    // zxsht runs nested scripts with the zxsh installed beside it.
    const zxsh_bin = b.addWriteFiles();
    const zxsh = zxsh_bin.addCopyFile(parity_exe.getEmittedBin(), "zxsh");
    const zxsht = zxsh_bin.addCopyFile(parity_dep.artifact("zxsht").getEmittedBin(), "zxsht");
    _ = zxsh_bin.addCopyFile(parity_dep.artifact("xsh-test-helper").getEmittedBin(), "xsh-test-helper");
    const fleet = b.step("zxsh-buildlib", "Run Buildlib's full check plan with the parity binaries");
    const buildlib = b.option([]const u8, "zxsh-buildlib", "Buildlib checkout to exercise during zxsh-parity");
    if (buildlib) |checkout| {
        // Authenticate the checkout before executing its pinned product bootstrap.
        // Do not use the experimental ZXSH to acquire or qualify itself.
        const pinned_buildlib = "27b1edeac487e88a971552f7f458ea6c3d38c63a";
        const head = b.addSystemCommand(&.{ "git", "-C", checkout, "rev-parse", "HEAD" });
        head.setCwd(b.path("."));
        head.expectStdOutEqual(pinned_buildlib ++ "\n");
        head.has_side_effects = true;
        const clean = b.addSystemCommand(&.{ "git", "-C", checkout, "status", "--porcelain", "--untracked-files=all" });
        clean.setCwd(b.path("."));
        clean.expectStdOutEqual("");
        clean.has_side_effects = true;

        const bootstrap = b.addSystemCommand(&.{ "sh", "bootstrap/xsh-products" });
        bootstrap.setCwd(if (std.Io.Dir.path.isAbsolute(checkout)) b.graph.cwdRelativePath(checkout) else b.path(checkout));
        bootstrap.step.dependOn(&head.step);
        bootstrap.step.dependOn(&clean.step);
        bootstrap.has_side_effects = true;
        const provenance = bootstrap.addOutputFileArg("rust.json");
        const runtime_paths = bootstrap.captureStdOut(.{});

        // Buildlib's bootstrap/buildlib-tasks select_cache/acquire_runtime use
        // this absolute directory and the verified digest as the product name.
        // The gate independently validates the returned paths and hashes.
        const env = &b.graph.environ_map;
        const runner_temp = env.get("RUNNER_TEMP") orelse "";
        const xdg_cache = env.get("XDG_CACHE_HOME") orelse "";
        const home = env.get("HOME") orelse "";
        const cache_base = if (runner_temp.len != 0)
            runner_temp
        else if (xdg_cache.len != 0)
            xdg_cache
        else if (home.len != 0)
            b.pathJoin(&.{ home, ".cache" })
        else
            "";
        if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64 or !std.Io.Dir.path.isAbsolute(cache_base)) {
            fleet.dependOn(&b.addFail("zxsh-buildlib requires a Linux x86-64 host and an absolute Buildlib runtime cache").step);
        } else {
            const pinned_xsh = b.pathJoin(&.{ cache_base, "buildlib-xsh", "4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f" });
            const run = b.addSystemCommand(&.{ pinned_xsh, "./scripts/zxsh-buildlib-gate.xsh", "--", checkout });
            run.setCwd(b.path("."));
            run.addFileArg(zxsh);
            run.addFileArg(zxsht);
            run.addFileArg(provenance);
            run.addFileArg(runtime_paths);
            fleet.dependOn(&run.step);
        }
        parity_step.dependOn(fleet);
    } else {
        fleet.dependOn(&b.addFail("set -Dzxsh-buildlib to the Buildlib checkout path").step);
    }
    const repomod = b.step("zxsh-repomod", "Run the full pinned Stuff Repomod suite with the parity binaries");
    const stuff = b.option([]const u8, "zxsh-repomod", "Stuff checkout for the pinned Repomod fleet gate");
    const repomod_tools = b.option([]const u8, "zxsh-repomod-tools", "Repomod fixture tools and cache directory");
    if (stuff != null and repomod_tools != null) {
        const run = b.addSystemCommand(&.{ "sh", "./scripts/zxsh-repomod-gate.sh", stuff.?, repomod_tools.? });
        run.setCwd(b.path("."));
        run.addFileArg(zxsht);
        repomod.dependOn(&run.step);
    } else {
        repomod.dependOn(&b.addFail("set both -Dzxsh-repomod and -Dzxsh-repomod-tools").step);
    }
    if (stuff != null or repomod_tools != null) parity_step.dependOn(repomod);
    const qualify = b.step("zxsh-qualify", "Run ZXSH parity with both Buildlib and Repomod");
    if (buildlib != null and stuff != null and repomod_tools != null) {
        qualify.dependOn(parity_step);
    } else {
        qualify.dependOn(&b.addFail("zxsh-qualify requires -Dzxsh-buildlib, -Dzxsh-repomod and -Dzxsh-repomod-tools").step);
    }
    const parity_controls = b.addSystemCommand(parity_command);
    parity_controls.addArgs(&.{ "--self-test", "--candidate-from-build", "--native" });
    parity_controls.setCwd(b.path("."));
    parity_controls.addFileArg(zxsht);
    const parity_run = b.addSystemCommand(parity_command);
    parity_run.addArgs(&.{ "--candidate-from-build", "--candidate" });
    parity_run.setCwd(b.path("."));
    parity_run.addFileArg(zxsh);
    parity_run.addArg("--trace-tool");
    parity_run.addFileArg(zxsht);
    parity_run.step.dependOn(&parity_controls.step);
    const sweep_step = b.step("zxsh-sweep", "Compare scripts and core checks independently of native compatibility");
    sweep_step.dependOn(addSweep(b, parity_command, zxsh, zxsht));
    const parity_sweep = addSweep(b, parity_command, zxsh, zxsht);
    parity_sweep.dependOn(&parity_run.step);
    parity_step.dependOn(parity_sweep);

    const progress_step = b.step("zxsh-progress", "Check zxsh's native passes and per-file gaps against the committed baselines");
    const progress_native = b.addSystemCommand(parity_command);
    progress_native.addArgs(&.{ "--candidate-from-build", "--native" });
    progress_native.setCwd(b.path("."));
    progress_native.addFileArg(zxsht);
    if (parity_milestone) |name| progress_native.addArgs(&.{ "--milestone", name });
    const frontier_step = b.step("zxsh-frontier", "Compare per-file gaps with the recorded ZXSH frontier");
    frontier_step.dependOn(addFrontier(b, parity_command, zxsht));
    const progress_frontier = addFrontier(b, parity_command, zxsht);
    progress_frontier.dependOn(&progress_native.step);
    progress_step.dependOn(progress_frontier);
    parity_sweep.dependOn(progress_frontier);

    const lint_proof_step = b.step("lint-proof", "Prove root lint reports injected violations");
    const lint_proof_run = b.addSystemCommand(&.{"./scripts/lint-proof.sh"});
    lint_proof_run.setCwd(b.path("."));
    lint_proof_step.dependOn(&lint_proof_run.step);

    const offline_step = b.step("offline-check", "Fresh relocated checkout with external compiler sentinel");
    const offline_run = b.addSystemCommand(&.{"./scripts/offline-check.sh"});
    offline_run.setCwd(b.path("."));
    offline_step.dependOn(&offline_run.step);

    const fuzz_lane = b.addExecutable(.{
        .name = "fuzz-lane",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/fuzz_lane.zig"),
            .target = b.graph.host,
        }),
    });
    const fuzz_lane_test = b.step("test-fuzz-lane", "Prove the fuzz lane fails on a target that fails, crashes, hangs or never starts");
    addFuzzLaneTests(b, fuzz_lane_test, fuzz_lane);

    for (catalog.packages) |pkg| {
        if (module_filter) |only| {
            if (!std.mem.eql(u8, only, pkg.name)) continue;
        }
        if (std.mem.eql(u8, pkg.name, "uring") and builtin.os.tag != .linux) {
            std.debug.print("test-unit: skipping uring (Linux io_uring; host is {s})\n", .{@tagName(builtin.os.tag)});
            continue;
        }
        const dep = openDependency(&ctx, pkg);
        ctx.dependencies.put(b.allocator, pkg.name, dep) catch @panic("OOM");

        var package_unit_step: ?*std.Build.Step = null;
        if (std.mem.eql(u8, pkg.name, "http")) {
            const step = requireDepStep(dep, "test-unit", pkg.name);
            unit.dependOn(step);
            offline_unit.dependOn(step);
            integration.dependOn(requireDepStep(dep, "test-integration", pkg.name));
            e2e.dependOn(requireDepStep(dep, "test-e2e", pkg.name));
            package_unit_step = step;
        } else if (pkg.has_test) {
            const step = requireDepStep(dep, "test", pkg.name);
            unit.dependOn(step);
            if (!std.mem.eql(u8, pkg.name, "zio")) offline_unit.dependOn(step);
            package_unit_step = step;
        }
        if (package_unit_step) |step| {
            const module_unit = b.step(
                b.fmt("test-unit-{s}", .{pkg.name}),
                b.fmt("Unit tests for {s}", .{pkg.name}),
            );
            module_unit.dependOn(step);
        }
        if (pkg.bench == .portable or (pkg.bench == .linux and target.result.os.tag == .linux)) {
            attachPackageStep(b, bench, dep, pkg.name);
        }
        if (pkg.fuzz) |name| {
            const step = addPackageFuzz(b, fuzz_lane, requireDepStep(dep, name, pkg.name), pkg.name, fuzz_options);
            fuzz.dependOn(step);
            if (std.mem.eql(u8, pkg.name, "http")) {
                b.step("fuzz-http", "Build and run HTTP fuzz entry points").dependOn(step);
            }
        }
    }

    if (module_filter == null) {
        component.dependOn(fuzz_lane_test);
        const runner: std.Build.Step.Compile.TestRunner = .{
            .path = ctx.dependencies.get("testingx").?.path("src/runner.zig"),
            .mode = .simple,
        };
        addCrossTest(b, &ctx, component, "component", "tests/component.zig", &.{ "aho-corasick", "compress" }, runner);
        addCrossTest(b, &ctx, integration, "integration", "tests/integration.zig", &.{ "compress", "text", "utf" }, runner);
        addCrossTest(b, &ctx, e2e, "e2e", "tests/e2e.zig", &.{ "aho-corasick", "bencode", "compress", "pg", "stdx", "text", "utf" }, runner);
    }

    for ([_]*std.Build.Step{ unit, offline_unit, component, integration, e2e, bench, fuzz }) |step| {
        if (step.dependencies.items.len != 0) continue;
        const selection = module_filter orelse "all packages";
        step.dependOn(&b.addFail(b.fmt("{s}: no compatible work for {s}", .{ step.name, selection })).step);
    }

    const xsh_contract_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/xsh-contract/pilot_test.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_xsh_contract = b.addRunArtifact(xsh_contract_test);
    run_xsh_contract.setCwd(b.graph.cwdRelativePath("."));
    xsh_contract.dependOn(&run_xsh_contract.step);

    const qual_tls_dep = b.dependency("tls", .{
        .target = target,
        .optimize = optimize,
        .crypto = .native,
    });
    const qual_testingx_dep = b.dependencyLazy("testingx", .{ .target = target }) catch null;
    const qual_fixtures = b.createModule(.{
        .root_source_file = b.path("libs/tls/tests/fixtures/fixtures.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (qual_testingx_dep) |dep| qual_fixtures.addImport("testingx", dep.module("testingx"));

    const qual_primitives = b.addExecutable(.{
        .name = "qualification-primitives",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/qualification/src/primitives.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    qual_primitives.root_module.addImport("tls", qual_tls_dep.module("tls"));
    qual_primitives.root_module.addImport("crypto", qual_tls_dep.module("tls").import_table.get("crypto").?);

    const qual_handshake = b.addExecutable(.{
        .name = "qualification-handshake",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/qualification/src/handshake.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    qual_handshake.root_module.addImport("tls", qual_tls_dep.module("tls"));
    qual_handshake.root_module.addImport("fixtures", qual_fixtures);
    if (qual_testingx_dep) |dep|
        qual_handshake.root_module.addImport("testingx", dep.module("testingx"));

    const qual_primitives_bin = b.step("qualification-primitives-bin", "Build the native primitive qualification driver");
    qual_primitives_bin.dependOn(&b.addInstallArtifact(qual_primitives, .{}).step);
    const qual_handshake_bin = b.step("qualification-handshake-bin", "Build the native handshake cost driver");
    qual_handshake_bin.dependOn(&b.addInstallArtifact(qual_handshake, .{}).step);

    for ([_][]const u8{ "vectors", "differential", "timing", "bench", "handshake", "all" }) |lane| {
        const step = b.step(
            b.fmt("qualification-{s}", .{lane}),
            b.fmt("Run the {s} native qualification lane", .{lane}),
        );
        const run = b.addSystemCommand(&.{ "./tools/qualification/run.sh", lane });
        run.setCwd(b.path("."));
        step.dependOn(&run.step);
    }

    const tool_args = .{ .target = b.graph.host, .optimize = std.lang.Optimize.fast };
    const lint_exe = b.dependency("ziglint", tool_args).artifact("ziglint");
    const lint_run = addLintRun(b, &ctx, lint_exe);
    lint_run.addArg("build.zig");
    lint_run.addArg("build");
    lint_run.addArg("tests");
    lint.dependOn(&lint_run.step);
    for (catalog.packages) |pkg| {
        const directory = switch (pkg.tier) {
            .library => "libs",
            .tool => "tools",
            .app => "apps",
            .support_vendor => continue,
        };
        // A package that owes a rule gets a run of its own.
        const run = if (pkg.lint_debt.len == 0) lint_run else addLintRun(b, &ctx, lint_exe);
        for (pkg.lint_debt) |rule| run.addArgs(&.{ "--ignore", rule });
        run.addArg(b.fmt("{s}/{s}/{s}", .{ directory, pkg.name, pkg.src }));
        lint.dependOn(&run.step);
    }

    const docgen_exe = b.dependency("docgen", tool_args).artifact("docgen");
    const zigdoc_exe = b.dependency("zigdoc", tool_args).artifact("zigdoc");
    docs.dependOn(&zigdoc_exe.step);

    // The generated references document the checked-out BPOZ source, not
    // the upstream imports. Callers publishing a revision-bound reference
    // pass its commit; the default links to the current repository branch.
    const docs_revision = b.option(
        []const u8,
        "docs-source-revision",
        "Source revision or branch used by generated API documentation",
    ) orelse "main";

    const ApiDocs = struct {
        fn add(
            builder: *std.Build,
            step: *std.Build.Step,
            docgen: *std.Build.Step.Compile,
            title: []const u8,
            root: []const u8,
            dest: []const u8,
            revision: []const u8,
        ) void {
            const run = builder.addRunArtifact(docgen);
            // Docgen discovers relative imports during extraction; the build
            // graph does not have their full input list. Regenerate only when
            // docs is requested rather than serving stale cached references.
            run.has_side_effects = true;
            run.setCwd(builder.path("."));
            run.addArgs(&.{
                "--root",     root,
                "--title",    title,
                "--repo-url", "https://github.com/joshuarli/big-pile-of-zig",
                "--rev",      revision,
                "--format",   "json",
                "--out",
            });
            const api_dir = run.addOutputDirectoryArg2("api", .{});
            step.dependOn(&builder.addInstallDirectory(.{
                .source_dir = api_dir,
                .install_dir = .prefix,
                .install_subdir = dest,
            }).step);
        }

        fn selected(filter: ?[]const u8, name: []const u8) bool {
            return if (filter) |only| std.mem.eql(u8, only, name) else true;
        }
    };

    // One primary source reference for every exported library. Use the
    // catalog rather than another hand-maintained list of package names.
    for (catalog.packages) |pkg| {
        if (pkg.tier != .library or !ApiDocs.selected(module_filter, pkg.name)) continue;
        const entry = if (std.mem.eql(u8, pkg.name, "tui")) "main.zig" else "root.zig";
        ApiDocs.add(
            b,
            docs,
            docgen_exe,
            pkg.name,
            b.fmt("libs/{s}/src/{s}", .{ pkg.name, entry }),
            b.fmt("docs/{s}", .{pkg.name}),
            docs_revision,
        );
    }

    // Public integration and donor modules that are independent roots,
    // not relative re-exports expandable from a primary reference.
    const ExtraDoc = struct { package: []const u8, title: []const u8, root: []const u8 };
    for ([_]ExtraDoc{
        .{ .package = "dirs", .title = "known-folders", .root = "libs/dirs/known-folders.zig" },
        .{ .package = "patch", .title = "aegis", .root = "libs/patch/aegis.zig" },
        .{ .package = "patch", .title = "parallax", .root = "libs/patch/src/parallax.zig" },
        .{ .package = "walk", .title = "dirent", .root = "libs/walk/src/walker/dirent.zig" },
        .{ .package = "walk", .title = "walker", .root = "libs/walk/src/walker.zig" },
        .{ .package = "walk", .title = "zlob_flags", .root = "libs/walk/src/flags.zig" },
        .{ .package = "walk", .title = "zlob_core", .root = "libs/walk/src/zlob.zig" },
        .{ .package = "walk", .title = "zlob", .root = "libs/walk/src/lib.zig" },
        .{ .package = "quic", .title = "quic-io", .root = "libs/quic/src/io.zig" },
        .{ .package = "quic", .title = "quic-tls", .root = "libs/quic/src/tls.zig" },
        .{ .package = "http", .title = "http_tls", .root = "libs/http/src/http_tls.zig" },
        .{ .package = "grpc", .title = "grpc_tls", .root = "libs/grpc/src/tls.zig" },
        .{ .package = "tls", .title = "tls_nonblocking", .root = "libs/tls/integrations/tls-nonblocking/src/root.zig" },
        .{ .package = "tls", .title = "tls_std", .root = "libs/tls/integrations/tls-std/src/root.zig" },
        .{ .package = "tls", .title = "tls_ktls", .root = "libs/tls/integrations/tls-ktls/src/root.zig" },
    }) |source| {
        if (!ApiDocs.selected(module_filter, source.package)) continue;
        ApiDocs.add(
            b,
            docs,
            docgen_exe,
            source.title,
            source.root,
            b.fmt("docs/{s}/{s}", .{ source.package, source.title }),
            docs_revision,
        );
    }

    // The exporter also ships the ZXSH application and two vendor packages.
    if (ApiDocs.selected(module_filter, "zxsh")) {
        ApiDocs.add(b, docs, docgen_exe, "zxsh", "apps/zxsh/src/zxsh.zig", "docs/zxsh", docs_revision);
    }
    if (ApiDocs.selected(module_filter, "zio")) {
        ApiDocs.add(b, docs, docgen_exe, "zio", "vendor/zio/src/zio.zig", "docs/zio", docs_revision);
    }
    if (ApiDocs.selected(module_filter, "sqlite3")) {
        // This is a C static library, not a Zig API module. Its documented
        // public header and packaging notes are the reference.
        docs.dependOn(&b.addInstallFile(b.path("vendor/sqlite3/README.md"), "docs/sqlite3/README.md").step);
        docs.dependOn(&b.addInstallFile(b.path("vendor/sqlite3/src/sqlite3.h"), "docs/sqlite3/sqlite3.h").step);
    }

    const graph_exe = b.addExecutable(.{
        .name = "module-graph",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/graph.zig"),
            .target = b.graph.host,
            .optimize = .fast,
        }),
    });
    const graph_run = b.addRunArtifact(graph_exe);
    if (module_filter) |only| graph_run.addArg(only);
    graph_step.dependOn(&graph_run.step);

    const static_check = b.addSystemCommand(&.{"./scripts/check.sh"});
    static_check.setCwd(b.path("."));
    check.dependOn(&static_check.step);
    check.dependOn(&graph_run.step);

    const verify_run = b.addSystemCommand(&.{"./scripts/verify.sh"});
    verify_run.setCwd(b.path("."));
    verify_run.addArg(@tagName(crypto));
    verify.dependOn(&verify_run.step);

    qualification_receipt.add(b);
    // This build keeps the default install step: add the check, do not replace it.
    b.getInstallStep().dependOn(check);
}

fn addSweep(b: *std.Build, command: []const []const u8, zxsh: std.Build.LazyPath, zxsht: std.Build.LazyPath) *std.Build.Step {
    const run = b.addSystemCommand(command);
    run.addArgs(&.{ "--sweep", "--candidate-from-build", "--candidate" });
    run.setCwd(b.path("."));
    run.addFileArg(zxsh);
    run.addArg("--trace-tool");
    run.addFileArg(zxsht);
    return &run.step;
}

fn addFrontier(b: *std.Build, command: []const []const u8, zxsht: std.Build.LazyPath) *std.Build.Step {
    const run = b.addSystemCommand(command);
    run.addArgs(&.{ "--candidate-from-build", "--frontier" });
    run.setCwd(b.path("."));
    run.addFileArg(zxsht);
    return &run.step;
}

fn addCrossTest(
    b: *std.Build,
    ctx: *Context,
    step: *std.Build.Step,
    name: []const u8,
    root_file: []const u8,
    names: []const []const u8,
    runner: std.Build.Step.Compile.TestRunner,
) void {
    var imports: [16]std.Build.Module.Import = undefined;
    for (names, 0..) |dep_name, i| {
        const pkg = catalog.find(dep_name) orelse std.debug.panic("unknown cross-test dependency {s}", .{dep_name});
        const dep = ctx.dependencies.get(dep_name) orelse std.debug.panic("missing dependency {s}", .{dep_name});
        imports[i] = .{ .name = pkg.module orelse dep_name, .module = dep.module(pkg.module orelse dep_name) };
    }
    const mod = b.createModule(.{
        .root_source_file = b.path(root_file),
        .target = ctx.target,
        .optimize = ctx.optimize,
        .imports = imports[0..names.len],
    });
    const test_exe = b.addTest(.{ .root_module = mod, .test_runner = runner });
    step.dependOn(&b.addRunArtifact(test_exe).step);
    _ = name;
}

fn openDependency(ctx: *Context, pkg: catalog.Package) *std.Build.Dependency {
    if (pkg.no_options) {
        return ctx.b.dependency(pkg.dependency, .{});
    }
    if (std.mem.eql(u8, pkg.name, "http")) {
        return ctx.b.dependency(pkg.dependency, .{
            .target = ctx.target,
            .optimize = ctx.optimize,
            .crypto = ctx.crypto,
            .h3 = true,
        });
    }
    if (pkg.crypto_option) {
        return ctx.b.dependency(pkg.dependency, .{
            .target = ctx.target,
            .optimize = ctx.optimize,
            .crypto = ctx.crypto,
        });
    }
    return ctx.b.dependency(pkg.dependency, .{
        .target = ctx.target,
        .optimize = ctx.optimize,
    });
}

fn depStep(dep: *std.Build.Dependency, name: []const u8) ?*std.Build.Step {
    const package_context = if (comptime @hasField(std.Build.Dependency, "package")) dep.package else dep.builder;
    const top = package_context.top_level_steps.get(name) orelse return null;
    return &top.step;
}

fn requireDepStep(dep: *std.Build.Dependency, name: []const u8, pkg: []const u8) *std.Build.Step {
    return depStep(dep, name) orelse std.debug.panic("{s} has no registered {s} step", .{ pkg, name });
}

fn attachPackageStep(b: *std.Build, lane: *std.Build.Step, dep: *std.Build.Dependency, pkg: []const u8) void {
    const step = depStep(dep, lane.name) orelse
        &b.addFail(b.fmt("{s} advertises {s} but has no registered step", .{ pkg, lane.name })).step;
    lane.dependOn(step);
}

/// The lane over the test executables that `package_step` runs. Those run steps
/// must stay out of the graph: `--fuzz=N` mutates any it finds and hides the
/// failures. With none in it the build runner stops with "no fuzz tests found".
fn addPackageFuzz(
    b: *std.Build,
    lane: *std.Build.Step.Compile,
    package_step: *std.Build.Step,
    name: []const u8,
    options: FuzzOptions,
) *std.Build.Step {
    const run = addFuzzRun(b, lane, name, options);
    // The Linux record check wants a "run test" step below every test lane, and
    // the driver fails when it finds no test to run.
    run.setName(b.fmt("run test {s} fuzz targets", .{name}));
    run.has_side_effects = true;
    var found = false;
    for (package_step.dependencies.items) |dependency| {
        const package_run = dependency.cast(std.Build.Step.Run) orelse continue;
        const tests = package_run.producer orelse continue;
        if (!tests.kind.isTest()) continue;
        found = true;
        addFuzzTests(b, run, tests, options);
        if (package_run.cwd) |cwd| run.setCwd(cwd);
    }
    // A lane of its own kind, such as tools/fuzz, already reports its failures.
    return if (found) &run.step else package_step;
}

fn addFuzzRun(
    b: *std.Build,
    lane: *std.Build.Step.Compile,
    name: []const u8,
    options: FuzzOptions,
) *std.Build.Step.Run {
    const run = b.addRunArtifact(lane);
    run.setName(b.fmt("fuzz {s}", .{name}));
    run.addArgs(&.{ "--package", name, "--out" });
    run.addDirectoryArg(b.path(".work/fuzz"));
    run.addArgs(&.{ "--seed", b.fmt("{d}", .{options.seed}) });
    run.addArgs(&.{ "--target", options.target });
    run.addArgs(&.{ "--hang-seconds", b.fmt("{d}", .{options.hang_seconds}) });
    if (options.runs) |runs| run.addArgs(&.{ "--runs", runs });
    return run;
}

/// Adds one test executable to a lane twice: as it is, for its seeds and the
/// list of targets, and instrumented, for the mutations.
fn addFuzzTests(
    b: *std.Build,
    run: *std.Build.Step.Run,
    tests: *std.Build.Step.Compile,
    options: FuzzOptions,
) void {
    run.addArg("--tests");
    // Only the built-in runner says which tests are fuzz targets.
    run.addArtifactArg2(if (tests.test_runner == null) tests else b.addTest(.{
        .name = tests.name,
        .root_module = tests.root_module,
        .filters = tests.filters,
    }), .{});
    if (options.runs == null) {
        run.addArg("");
        return;
    }
    const module = b.allocator.create(std.Build.Module) catch @panic("OOM");
    module.* = tests.root_module.*;
    module.fuzz = true;
    // Only LLVM emits the counters the fuzzer reads.
    run.addArtifactArg2(b.addTest(.{
        .name = b.fmt("{s}-fuzz", .{tests.name}),
        .root_module = module,
        .filters = tests.filters,
        .use_llvm = true,
    }), .{});
}

fn addFuzzLaneTests(b: *std.Build, step: *std.Build.Step, lane: *std.Build.Step.Compile) void {
    step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = lane.root_module })).step);

    const planted = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/fuzz_lane.zig"),
        .target = b.graph.host,
    }) });
    const Case = struct { name: []const u8, target: []const u8, code: u8, expect: []const []const u8 };
    for ([_]Case{
        .{ .name = "clean", .target = "mutation: clean", .code = 0, .expect = &.{
            "1 of 1 tests passed",
            "ok 'fuzz_lane.test.mutation: clean': ",
            "mutation: 1 of 1 targets passed, ",
        } },
        .{ .name = "planted", .target = "mutation", .code = 1, .expect = &.{
            "FAILED 'fuzz_lane.test.mutation: returns an error': exited with code 1",
            "input of 'fuzz_lane.test.mutation: returns an error' saved to ",
            "FAILED 'fuzz_lane.test.mutation: crashes': terminated with signal ",
            "input of 'fuzz_lane.test.mutation: crashes' saved to ",
            "FAILED 'fuzz_lane.test.mutation: hangs': hung: no input finished in 5s",
            "input of 'fuzz_lane.test.mutation: hangs' saved to ",
            "FAILED 'fuzz_lane.test.mutation: never starts': ended early after 0 of 200 inputs",
            "mutation: 1 of 5 targets passed, ",
        } },
        .{ .name = "replay", .target = "replay", .code = 1, .expect = &.{
            "FAILED replay of 'fuzz_lane.test.replay: returns an error'",
            "FAILED replay of 'fuzz_lane.test.replay: crashes'",
            "1 of 3 tests passed",
            "mutation: 1 of 1 targets passed, ",
            "error: 2 tests failed in replay",
        } },
        .{ .name = "unmatched", .target = "absent", .code = 1, .expect = &.{
            "error: no fuzz target matches 'absent'",
        } },
    }) |case| {
        const options: FuzzOptions = .{ .runs = "200", .seed = 0, .target = case.target, .hang_seconds = 5 };
        const run = addFuzzRun(b, lane, b.fmt("lane-test-{s}", .{case.name}), options);
        addFuzzTests(b, run, planted, options);
        for (case.expect) |text| run.expectStdErrMatch(text);
        run.expectExitCode(case.code);
        step.dependOn(&run.step);
    }

    const options: FuzzOptions = .{ .runs = "200", .seed = 0, .target = "mutation: clean", .hang_seconds = 5 };
    const unstarted = addFuzzRun(b, lane, "lane-test-unstarted", options);
    unstarted.addArg("--tests");
    unstarted.addArtifactArg(planted);
    unstarted.addFileArg(b.path("tests/fuzz_lane.zig"));
    unstarted.expectStdErrMatch("FAILED 'fuzz_lane.test.mutation: clean': cannot start ");
    unstarted.expectStdErrMatch("mutation: 0 of 1 targets passed, 0 inputs ran");
    unstarted.expectExitCode(1);
    step.dependOn(&unstarted.step);
}

fn addLintRun(b: *std.Build, ctx: *const Context, exe: *std.Build.Step.Compile) *std.Build.Step.Run {
    const run = b.addRunArtifact(exe);
    run.expectExitCode(0);
    run.has_side_effects = true;
    run.setCwd(b.path("."));
    var dependencies = ctx.dependencies.valueIterator();
    while (dependencies.next()) |dependency| addLintImports(run, dependency.*);
    return run;
}

fn addLintImports(run: *std.Build.Step.Run, dependency: *std.Build.Dependency) void {
    const package_context = if (comptime @hasField(std.Build.Dependency, "package")) dependency.package else dependency.builder;
    for (package_context.modules.values()) |module| {
        const source = module.root_source_file orelse continue;
        if (source != .src_path) continue;
        for (module.import_table.keys(), module.import_table.values()) |name, imported| {
            const root = imported.root_source_file orelse continue;
            if (root != .src_path) continue;
            run.addArg("--module-import");
            run.addDirectoryArg2(source.dirname(), .{});
            run.addArg(name);
            run.addFileArg(root);
        }
    }
}
