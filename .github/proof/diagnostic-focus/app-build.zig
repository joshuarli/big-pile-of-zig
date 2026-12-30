const std = @import("std");

/// A cross target named without a CPU, or with the baseline CPU, builds for the fleet floor, armv8-a+crypto or
/// x86-64-v3 with AES, PCLMUL and ADX. Below it std.crypto selects its software AES,
/// whose parallel block functions do not compile with the pinned Zig.
fn cpuFloor(b: *std.Build, target: std.Build.ResolvedTarget) std.Build.ResolvedTarget {
    var query = target.query;
    const unspecified = query.cpu_model == .determined_by_arch_os or query.cpu_model == .baseline;
    if (!unspecified or !query.cpu_features_add.isEmpty() or !query.cpu_features_sub.isEmpty()) return target;
    switch (target.result.cpu.arch) {
        .aarch64 => {
            if (target.result.cpu.has(.aarch64, .aes)) return target;
            query.cpu_features_add = std.Target.aarch64.featureSet(&.{ .aes, .sha2 });
        },
        .x86_64 => {
            if (target.result.cpu.has(.x86, .aes) and target.result.cpu.has(.x86, .avx)) return target;
            query.cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v3 };
            query.cpu_features_add = std.Target.x86.featureSet(&.{ .aes, .pclmul, .adx });
        },
        else => return target,
    }
    return b.resolveTargetQuery(query);
}

pub fn build(b: *std.Build) void {
    const target = cpuFloor(b, b.standardTargetOptions(.{}));
    const optimize = b.standardOptimizeOption(.{});
    const native_tests = b.option(bool, "native-tests", "Enable fixture account paths in the native verification build") orelse false;
    const build_options = b.addOptions();
    build_options.addOption(bool, "native_tests", native_tests);
    const source_revision = b.option([]const u8, "source-revision", "Source revision that `zxsh --version` names: 40 lowercase hex digits");
    if (source_revision) |revision| {
        if (revision.len != 40 or std.mem.indexOfNone(u8, revision, "0123456789abcdef") != null)
            std.process.fatal("source-revision must be 40 lowercase hex digits, not '{s}'", .{revision});
    }
    build_options.addOption(?[]const u8, "source_revision", source_revision);
    const args = .{ .target = target, .optimize = optimize };
    const sys = b.dependency("sys", args).module("sys");
    const process = b.dependency("process", args).module("process");
    const zio = b.dependency("zio", args).module("zio");
    const sqlite = b.dependency("sqlite", args).module("sqlite");
    const text = b.dependency("text", args).module("text");
    const trust = b.dependency("trust", args).module("trust");
    const json = b.dependency("json", args).module("json");
    const regex = b.dependency("regex", args).module("regex");
    const rootfs = b.dependency("rootfs", args).module("rootfs");
    const datetime = b.dependency("datetime", args).module("datetime");
    const digest = b.dependency("digest", args).module("digest");
    const posix_regex = b.dependency("posix_regex", args).module("posix-regex");
    const walk = b.dependency("walk", args).module("walk");
    const net = b.dependency("net", args).module("net");
    const compress = b.dependency("compress", args).module("compress");
    const archive = b.dependency("archive", args).module("archive");
    const cpio = b.dependency("cpio", args).module("cpio");
    const ssh = b.dependency("ssh", args).module("ssh");
    const http = b.dependency("http", args).module("http");
    const stdx = b.dependency("stdx", args).module("stdx");
    const tls = b.dependency("tls", args).module("tls");
    const patch = b.dependency("patch", args).module("patch");
    const ini = b.dependency("ini", args).module("ini");
    const csv = b.dependency("csv", args).module("csv");
    const yaml = b.dependency("yaml", args).module("yaml");
    const toml = b.dependency("toml", args).module("toml");
    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "compress", .module = compress },
        .{ .name = "archive", .module = archive },
        .{ .name = "cpio", .module = cpio },
        .{ .name = "datetime", .module = datetime },
        .{ .name = "digest", .module = digest },
        .{ .name = "ini", .module = ini },
        .{ .name = "csv", .module = csv },
        .{ .name = "yaml", .module = yaml },
        .{ .name = "toml", .module = toml },
        .{ .name = "json", .module = json },
        .{ .name = "net", .module = net },
        .{ .name = "patch", .module = patch },
        .{ .name = "http", .module = http },
        .{ .name = "stdx", .module = stdx },
        .{ .name = "tls", .module = tls },
        .{ .name = "tls_nonblocking", .module = b.dependency("tls", args).module("tls_nonblocking") },
        .{ .name = "posix-regex", .module = posix_regex },
        .{ .name = "sys", .module = sys },
        .{ .name = "process", .module = process },
        .{ .name = "regex", .module = regex },
        .{ .name = "rootfs", .module = rootfs },
        .{ .name = "zio", .module = zio },
        .{ .name = "sqlite", .module = sqlite },
        .{ .name = "ssh", .module = ssh },
        .{ .name = "text", .module = text },
        .{ .name = "trust", .module = trust },
        .{ .name = "walk", .module = walk },
        .{ .name = "zxsh_options", .module = build_options.createModule() },
        .{ .name = "xsh_api", .module = b.createModule(.{ .root_source_file = b.path("compat/inventory/api.tsv") }) },
    };

    const root = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = imports,
    });
    const exe = b.addExecutable(.{ .name = "zxsh", .root_module = root });
    if (target.result.os.tag == .linux) exe.stack_size = 0;
    b.installArtifact(exe);

    const tool = b.addExecutable(.{ .name = "zxsht", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main_xsht.zig"),
        .target = target,
        .optimize = optimize,
        .imports = imports,
    }) });
    b.installArtifact(tool);

    const test_helper = b.addExecutable(.{ .name = "xsh-test-helper", .root_module = b.createModule(.{
        .root_source_file = b.path("src/test_helper.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    }) });
    b.installArtifact(test_helper);

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = imports,
    }) });
    const test_paths = b.addOptions();
    test_paths.addOptionPath("zxsht", tool.getEmittedBin());
    test_paths.addOptionPath("zxsh", exe.getEmittedBin());
    test_paths.addOptionPath("xsh_test_helper", test_helper.getEmittedBin());
    tests.root_module.addOptions("test_paths", test_paths);
    b.step("test", "Run zxsh tests").dependOn(&b.addRunArtifact(tests).step);

    // These source-only native controls have no test_paths module or
    // dependency on the shipping interpreter, tool or test-helper binary.
    const scratch_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/scratch_unit_tests.zig"),
            .target = target,
            .optimize = optimize,
            .imports = imports,
            .link_libc = true,
        }),
        .filters = &.{
            "proc status streaming admission rejects incomplete and over-limit input",
            "pre-fork peer credentials bind real worker and nested scope transfers",
            "native executable pin rejects replacement and nonnative child",
            "descriptor transfer rejects forged path identity and extra rights",
            "private coverage route distinguishes options values and literal words",
            "owned scope skips only default coverage descent and never explicit sources",
            "empty and rejected native selections need no private scope",
            "scratch temp base normalization is separate from private authority",
            "coverage root exclusion retains nonselected rows and real collection",
        },
    });
    b.step("test-scratch-unit", "Run source-only authenticated scratch and coverage scope controls").dependOn(&b.addRunArtifact(scratch_tests).step);

    const focused = b.step("test-focused", "Run zxsh tests matching -Dtest-filter");
    const filter = b.option([]const u8, "test-filter", "Test name substring for test-focused") orelse "";
    if (filter.len == 0) {
        focused.dependOn(&b.addFail("test-focused requires a nonempty -Dtest-filter=<substring>").step);
    } else {
        const selected = b.addTest(.{ .root_module = tests.root_module, .filters = &.{filter} });
        focused.dependOn(&b.addRunArtifact(selected).step);
    }
    // Inert proof-only build overlay: compile one named cohort using the exact
    // same modules and triplet paths as the install step. Never changes runtime source.
    const shared_unit = b.addTest(.{ .root_module = tests.root_module, .filters = &.{
        "closed named spreads never publish a Unit or poisoned operand plan",
        "closed positional Error payload diagnostics preserve grouped conversion and written spans",
        "ordinary Error payload span holds still reject invalid values",
        "committed match groups report their written comma without unsupported fallback",
        "grouped scalar pattern tests reject every simple written alias",
        "fieldless dynamic record list patterns preserve exact reference selection and aliases",
        "fieldless dynamic record list patterns retain conservative exhaustiveness and exact refusals",
        "fieldless dynamic record list pattern scope never permits projected open fields",
        "fieldless dynamic record predicate uses verified Any tag without material field projection",
        "grouped qualified nominal error fields preserve variant and original alias identity",
        "grouped qualified nominal error fields retain exact alias binding and primary diagnostics",
        "grouped qualified nominal error field scope refuses broader and malformed forms",
        "module graph origin evidence preserves alias identity and distinct acquisition kinds",
        "module graph fingerprint and file closure retain origin evidence",
        "root-bound source refuses external and replaced roots before consuming bytes",
    } });
    b.step("shared-focused-build", "Compile shared reviewed unit cohort without running it").dependOn(&b.addInstallArtifact(shared_unit, .{ .dest_sub_path = "shared-focused-test" }).step);
}
