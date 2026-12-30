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
        "runtime call defaults preserve omitted failure identity and supplied arguments",
        "runtime call defaults reject forged omissions and prologue edges",
        "runtime call defaults unwind with allocation failures",
        "runtime call defaults preflight lexical captures across call routes",
        "fused Result body list get mode is explicitly verified",
        "omitted arguments read the globals of their defaults from any caller",
        "a call that takes no default does not wait for the globals the default reads",
        "the verifier checks omitted stream arguments and default initialization",
        "the verifier checks a prepared Pure default's diagnostic span mode",
        "Pure handle entry points retain their checked signatures",
        "closed callable target is read before its argument effects",
        "the verifier refuses a function that accesses a global it does not capture",
        "recursive default graphs refuse instead of endlessly creating frames",
        "allocation failures release suspended stream frames",
        "allocation failure releases observed typed failures and live inputs",
        "prepared_cache wire format keeps every value and repeats no string",
        "prepared_cache rejects malformed varints, lengths, references and instructions",
        "prepared_cache round-trip, mandatory verifier, module-resolution invalidation, symlink, and concurrency",
        "the verifier checks deep default frame captures",
        "nested list record patterns and alternatives publish only matched values",
        "closed and dynamic list pattern aliases and typed predicates preserve matches",
        "structural final arms and record rest obey complete match and capture contracts",
        "verifier rejects forged dynamic list and typed element projections",
        "structural no-match terminal protects a value result's initialization",
        "list pattern aliases are not silently matched as plain syntax",
        "unsupported structured list elements cannot be equal by tag alone",
        "list match reachability counts only unguarded length coverage",
        "grep preserves order and shape in grouped pattern tests",
        "a list pattern's element may have several values",
        "pattern tests do not introduce bindings",
        "pattern tests reject alternation and misplaced list rests with Rust's codes",
        "list patterns around codec error variants remain unsupported",
        "alternative enum patterns bind the same payload name",
        "guarded wildcard match remains subject to exhaustiveness",
        "checked leaf cache misses, actual hits, identity and trace",
        "checked leaf cache bounded and rejects preexisting trace",
        "checked leaf publication cleans up allocations on every failure",
        "checked leaf facts preserve fresh closure indices and invalidate on source or domain change",
        "checked imports trace matches the original W9 assertions with native observation",
        "prepared module cache admission stays with the ordinary root host",
        "root-bound source refuses external and replaced roots before consuming bytes",
        "replay actual b293 legacy and counted child wire exactly",
        "foreign source, missing definition and synthetic zero statement refuse complete wire",
        "allocation exhaustion cannot publish a child receipt prefix",
        "decode and reproduce the actual pinned Rust child wire bytes",
        "truncated, duplicate, unknown and out-of-range child rows refuse",
        "strict v1 rejects rich unknown fields even when null",
        "failed rich child keeps its status and publishes no receipt",
        "actual trace event hooks carry original source spans and definition identity",
        "counted child source plan refuses foreign PCs and definitions",
        "sort and deduplicate real observation sites without losing distinct spans",
        "coverage identity changes for an edited import, load order or site",
        "out-of-range PCs and inverted source spans do not produce a plan",
        "count actual distinct branch target PCs and retain shared source sites",
        "proc status streaming admission rejects incomplete and over-limit input",
        "pre-fork peer credentials bind real worker and nested scope transfers",
        "native executable pin rejects replacement and nonnative child",
        "descriptor transfer rejects forged path identity and extra rights",
        "private coverage route distinguishes options values and literal words",
        "owned scope skips only default coverage descent and never explicit sources",
        "empty and rejected native selections need no private scope",
        "scratch temp base normalization is separate from private authority",
        "coverage root exclusion retains nonselected rows and real collection",
        "text patterns execute frozen reference assertions",
        "text patterns preserve reference rejections",
        "text patterns keep dynamic and optional subjects, aliases and failed captures distinct",
        "text pattern capture releases every partial allocation",
        "text pattern verifier rejects malformed encoded plans and wrong slots",
        "text pattern formatting preserves spellings and executable source",
        "text pattern lint notes exact binding positions only and never rewrites",
        "prepared_cache preserves text pattern plans and rejects valid-checksum malformed plans",
        "only matching spec letters are admitted",
        "malformed pattern or subject and wrong output shape leave slots unchanged",
        "captures borrow the subject and do not need an allocator",
        "every pinned numeric text-hole oracle matches or refuses atomically",
        "every pinned structural text-pattern oracle matches or refuses atomically",
        "encoded text plan admits only complete verified shapes",
        "text duplicate recovery masks outer names and preserves unique captures without accepting",
        "recorded generic requests match exact protocol flags command payload order and errno",
        "recorded parser rejects malformed unknown binary replies and later malformed lines",
        "recorded multicast delivery consumes per socket including errno and never reaches live transport",
        "recorded route acknowledgement uses strict production decoder for pinned malformed and size controls",
        "recorded fixture arena releases all backing allocations on failure",
        "recorded registry admission replacement and membership survive allocation failure",
        "recorded receive request and payload allocations retain cursor and ownership on failure",
        "recorded truncated receive owns its exact visible prefix on allocation failure",
        "recorded carrier open and close release exact ownership on allocation failure",
        "recorded carrier stale identity refuses a recycled private descriptor",
        "recorded adapter snapshots pinned regular fixture bytes on every call",
        "recorded carrier private pin does not fall through after out-of-band reuse",
        "recorded carrier private pin wins over an older closed exposed number",
        "written scope leaf retains the actual b293 nested context template bytes",
        "resource names bind only their written name span and resource rewrite is held",
        "written scopes match statement and value positions with exact b293 refactor output",
        "removed repeat reports both exact migration notes and recovers a range tree",
        "repeat migration trims only one enclosing count pair",
        "removed repeat migration spans a raw multiline count token",
        "grouped accept expressions retain authored options and command boundaries",
        "unsupported generic schema arguments remain unsupported syntax",
        "statement match arms may end at their block but value arms still need separators",
        "closed named spreads preserve original payload and native scalar execution",
        "closed named spreads preserve reference diagnostics without lowering invalid plans",
        "closed named spreads stop after propagation and check UInt publication",
        "closed named spreads keep excluded constructor forms rejected",
        "closed named spread snapshots release projected references on every allocation failure",
        "closed named spreads never publish a Unit or poisoned operand plan",
        "closed find spreads materialize checked integer starts without relabeling",
        "grouped accept expressions keep checked policy admission and refusal",
        "an ungrouped simple alternative alias does not bind earlier alternatives",
        "structural alternatives continue only after a consumed pipe",
        "record pattern duplicate captures keep only diagnostic scope",
        "structural pipe continuation retains checked alternative bindings",
    } });
    b.step("shared-focused-build", "Compile shared reviewed unit cohort without running it").dependOn(&b.addInstallArtifact(shared_unit, .{ .dest_sub_path = "shared-focused-test" }).step);
}
