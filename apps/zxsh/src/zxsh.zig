//! The script pipeline: load, parse, check, lower, verify, execute. Nothing
//! runs unless every earlier stage accepted the whole program.

const std = @import("std");
const leaf_cache = @import("checked_leaf_cache.zig");
pub const ast = @import("ast.zig");
pub const check = @import("check.zig");
pub const diag = @import("diag.zig");
pub const eval = @import("eval.zig");
pub const ir = @import("ir.zig");
pub const lower = @import("lower.zig");
pub const coverage_sites = @import("coverage_sites.zig");
pub const loader = @import("loader.zig");
const missing_import = @import("missing_import.zig");
pub const NearestName = check.NearestName;
pub const parser = @import("parser.zig");
pub const prep_profile = @import("prep_profile.zig");
pub const prepared_cache = @import("prepared_cache.zig");
pub const verify = @import("verify.zig");
test {
    _ = prepared_cache;
}
const source_mod = @import("source.zig");
const cli = @import("cli.zig");
const cli_projection = @import("cli_projection.zig");
const command_program = @import("command_program.zig");
pub const Source = source_mod.Source;

pub const max_source_bytes = 64 * 1024 * 1024;

pub const Options = struct {
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    err: *std.Io.Writer,
    path: []const u8,
    args: []const []const u8,
    arg_number_start: usize = 2,
    env: *const std.process.Environ.Map,
    stdout_file: ?std.Io.File = null,
    stderr_file: ?std.Io.File = null,
    stdin_closed: bool = false,
    stderr_closed: bool = false,
    checked_stdout: ?*@import("CheckedStdout.zig") = null,
    preparation_observation: ?std.Io.File = null,
    brief_preparation_refusal: bool = false,
    linux_fake: ?@import("test_linux_fake.zig").Fake = null,
    unix_fake: ?@import("test_unix_fake.zig").Fake = null,
};

pub const Prepared = union(enum) {
    program: struct { source: Source, ir: ir.Program, notes: []const diag.Diagnostic },
    rejected: struct {
        source: Source,
        diagnostics: []const diag.Diagnostic,
        analysis: ?Analysis = null,

        pub fn hasUnsupported(self: @This()) bool {
            return self.unsupportedReason() != null;
        }

        fn unsupportedReason(self: @This()) ?[]const u8 {
            for (self.diagnostics) |d| {
                if (std.mem.eql(u8, d.code, "zxsh.unsupported")) return d.message;
            }
            return null;
        }

        fn unsupportedReasons(self: @This(), arena: std.mem.Allocator) error{OutOfMemory}!?[]const u8 {
            var reasons: std.ArrayList(u8) = .empty;
            for (self.diagnostics, 0..) |d, index| {
                if (!std.mem.eql(u8, d.code, "zxsh.unsupported")) continue;
                const seen = for (self.diagnostics[0..index]) |earlier| {
                    if (std.mem.eql(u8, earlier.code, d.code) and std.mem.eql(u8, earlier.message, d.message)) break true;
                } else false;
                if (seen) continue;
                if (reasons.items.len != 0) try reasons.append(arena, '\n');
                try reasons.appendSlice(arena, d.message);
            }
            return if (reasons.items.len == 0) null else reasons.items;
        }
    },
};

pub const ScriptPreparation = union(enum) {
    prepared: Prepared,
    project_error: []const u8,
};

/// What a prepared program is for. A test file may only declare at its top
/// level, as XSH's test runner requires. A loaded module inherits the
/// entry's script argument type, even when it declares a procedure named main.
pub const Purpose = check.Purpose;

/// Parses, checks, lowers and verifies `text` alone: a `use` of anything but
/// a standard module is unresolved. A verification failure is an internal
/// error: lowering produced a program the verifier refuses.
pub fn prepare(arena: std.mem.Allocator, path: []const u8, text: []const u8, purpose: Purpose) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!Prepared {
    return prepareLoaded(arena, try loader.alone(arena, path, text), purpose);
}

pub fn prepareStandaloneAnalyzed(arena: std.mem.Allocator, path: []const u8, text: []const u8, purpose: Purpose, analysis: ?*Analysis) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!Prepared {
    return prepareLoadedAnalyzed(arena, try loader.alone(arena, path, text), purpose, analysis);
}

/// Finds the modules `text` imports on the host, then prepares them with it.
pub fn prepareScript(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, path: []const u8, text: []const u8, purpose: Purpose) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!ScriptPreparation {
    return prepareScriptAnalyzed(arena, io, env, path, text, purpose, null);
}

pub const Analysis = struct {
    entry: ast.Program,
    facts: check.Facts,
    loaded: ?loader.Loaded = null,
};

pub fn prepareScriptAnalyzed(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, path: []const u8, text: []const u8, purpose: Purpose, analysis: ?*Analysis) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!ScriptPreparation {
    return prepareCached(arena, io, env, path, text, purpose, analysis, null, null, null);
}

pub const CoveragePreparation = struct {
    loaded: ?loader.Loaded = null,
    recorder: coverage_sites.Recorder = .{},
};

/// Observations belong only to this uncached test preparation.
pub fn prepareTestCoverage(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, path: []const u8, text: []const u8, coverage: *CoveragePreparation) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!ScriptPreparation {
    return prepareCached(arena, io, env, path, text, .tests, null, null, coverage, null);
}

/// `prepareScript` to run with `args`. From the prepared cache it may load only what the command
/// they select can run.
fn prepareInvocation(options: Options, text: []const u8, leaves: ?*leaf_cache.Cache) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!ScriptPreparation {
    return prepareCached(options.arena, options.io, options.env, options.path, text, .run, null, options.args, null, leaves);
}

fn prepareCached(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, path: []const u8, text: []const u8, purpose: Purpose, analysis: ?*Analysis, args: ?[]const []const u8, coverage: ?*CoveragePreparation, leaves: ?*leaf_cache.Cache) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!ScriptPreparation {
    const cache_key = if (purpose == .run and analysis == null and coverage == null)
        prepared_cache.buildKey(arena, io, env, path, text)
    else
        null;
    if (cache_key) |key| {
        const part = if (args) |words| try loadPart(arena, key, path, words) else null;
        if (part orelse prepared_cache.load(arena, key)) |cached| {
            if (part == null) if (args) |words| try storeParts(arena, key, path, words, cached);
            if (prep_profile.current.active) {
                prep_profile.current.cache_status = "hit";
                prep_profile.current.files = cached.manifest.len + 1;
                prep_profile.current.source_bytes = cached.source.text.len;
                prep_profile.current.funcs = cached.program.functions.len;
                prep_profile.current.ir_insts = cached.program.code.len;
                prep_profile.current.ir_types = cached.program.types.len;
                prep_profile.current.ir_strings = cached.program.strings.len;
                prep_profile.current.ir_spans = cached.program.spans.len;
                prep_profile.current.ir_extra = cached.program.extra.len;
            }
            return .{ .prepared = .{ .program = .{ .source = cached.source, .ir = cached.program, .notes = cached.notes } } };
        }
        if (prep_profile.current.active) prep_profile.current.cache_status = "miss";
    }
    const cwd = std.process.currentPathAlloc(io, arena) catch ".";
    const load_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    const parse_before = prep_profile.current.parse_cpu_ns;
    return switch (try loader.load(arena, io, cwd, path, text, env.get("XSH_MODULE_PATH"))) {
        .loaded => |loaded| blk: {
            if (prep_profile.current.active) {
                const load_elapsed = prep_profile.cpuNs() -| load_start;
                const parse_delta = prep_profile.current.parse_cpu_ns -| parse_before;
                prep_profile.current.discover_load_cpu_ns += load_elapsed -| parse_delta;
                prep_profile.current.files = loaded.files.len;
                prep_profile.current.source_bytes = loaded.source.text.len;
                prep_profile.current.exprs = loaded.expr_count;
                prep_profile.current.rss_after_load_kib = prep_profile.currentRssKib();
            }
            if (coverage) |sites| sites.loaded = loaded;
            const result = try prepareImportingWithCoverage(arena, io, env, cwd, loaded, purpose, analysis, if (coverage) |sites| &sites.recorder else null, leaves);
            if (cache_key) |key| {
                if (result == .program and !result.program.ir.requiresModuleOrigins()) {
                    if (prepared_cache.describe(arena, key, loaded, result.program.source, result.program.ir, result.program.notes)) |entry| {
                        prepared_cache.write(arena, key, entry);
                        if (args) |words| try storeParts(arena, key, path, words, entry);
                    }
                }
            }
            break :blk .{ .prepared = result };
        },
        .project_error => |message| .{ .project_error = message },
    };
}

const interface_part = "interface";

fn commandPart(arena: std.mem.Allocator, index: u32) error{OutOfMemory}![]const u8 {
    return std.fmt.allocPrint(arena, "command-{d}", .{index});
}

/// The stored part that serves `args`: the selected command, or the interface where the arguments
/// select none. The interface may be out of date when it picks the command, so what the loaded
/// part says of the arguments, whose inputs are unchanged, has to agree.
fn loadPart(arena: std.mem.Allocator, key: prepared_cache.Key, path: []const u8, args: []const []const u8) error{OutOfMemory}!?prepared_cache.CachedEntry {
    const interface_key = try key.part(arena, interface_part);
    const interface = prepared_cache.loadUnchecked(arena, interface_key) orelse return null;
    const picked = try selection(arena, interface.program, path, args) orelse return null;
    const part = prepared_cache.load(arena, switch (picked) {
        .command => |index| try key.part(arena, try commandPart(arena, index)),
        .none => interface_key,
    }) orelse return null;
    if (picked == .command and !command_program.runs(part.program, picked.command)) return null;
    return if (std.meta.eql(@as(?Selection, picked), try selection(arena, part.program, path, args))) part else null;
}

fn storeParts(arena: std.mem.Allocator, key: prepared_cache.Key, path: []const u8, args: []const []const u8, whole: prepared_cache.CachedEntry) error{OutOfMemory}!void {
    if (whole.program.requiresModuleOrigins()) return;
    var part = whole;
    if (try selection(arena, whole.program, path, args)) |picked| switch (picked) {
        .command => |index| {
            part.program = try command_program.command(arena, whole.program, index) orelse return;
            prepared_cache.write(arena, try key.part(arena, try commandPart(arena, index)), part);
        },
        .none => {},
    };
    part.program = try command_program.interface(arena, whole.program) orelse return;
    part.source = Source.init(arena, whole.source.path, "") catch return;
    part.notes = &.{};
    prepared_cache.write(arena, try key.part(arena, interface_part), part);
}

const Selection = union(enum) { command: u32, none };

/// The command `args` select, or that they select none and running only reports it. Null when the
/// program has no commands or the arguments are not text, which is reported elsewhere.
fn selection(arena: std.mem.Allocator, program: ir.Program, path: []const u8, args: []const []const u8) error{OutOfMemory}!?Selection {
    const params = program.cli orelse return null;
    for (args) |arg| if (!std.unicode.utf8ValidateSlice(arg)) return null;
    var discard: std.Io.Writer.Discarding = .init(&.{});
    const routing = cli.route(arena, params, program.cli_entries, program.cli_description, path, args, &discard.writer, &discard.writer) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.WriteFailed => return null,
    };
    return switch (routing) {
        .selected => |selected| .{ .command = selected.index },
        .status => .none,
    };
}

pub fn prepareModule(arena: std.mem.Allocator, loaded: loader.Loaded, arguments: ir.ScriptArguments) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!eval.ModulePreparation {
    return switch (try prepareLoaded(arena, loaded, .{ .module = arguments })) {
        .program => |program| .{ .program = .{ .source = program.source, .ir = program.ir } },
        .rejected => |rejected| .{ .rejected = .{ .source = rejected.source, .diagnostics = rejected.diagnostics } },
    };
}

pub fn prepareModuleWithCheckedLeaves(arena: std.mem.Allocator, loaded: loader.Loaded, arguments: ir.ScriptArguments, leaves: *leaf_cache.Cache) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!eval.ModulePreparation {
    leaves.begin();
    return switch (try prepareLoadedWithCoverage(arena, loaded, .{ .module = arguments }, null, null, leaves)) {
        .program => |program| .{ .program = .{ .source = program.source, .ir = program.ir } },
        .rejected => |rejected| .{ .rejected = .{ .source = rejected.source, .diagnostics = rejected.diagnostics } },
    };
}

test "checked leaf facts preserve fresh closure indices and invalidate on source or domain change" {
    const t = std.testing;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(cwd);
    const trace_path = try std.fs.path.join(t.allocator, &.{ cwd, "trace.tsv" });
    defer t.allocator.free(trace_path);
    const shared_path = try std.fs.path.join(t.allocator, &.{ cwd, "shared.xsh" });
    defer t.allocator.free(shared_path);
    var cache = leaf_cache.Cache.init(t.allocator, t.io, trace_path);
    defer cache.deinit();

    const shared = "##! Shared value.\n## The shared value.\nexport const value = 42\n";
    const plugin = "##! A plugin.\nuse shared\n## The exported value.\nexport let value: Int = shared.value\n";
    const shifted = "##! A plugin.\nuse prefix\nuse shared\n## Other constant.\nexport const extra = 7\n## The exported value.\nexport let value: Int = shared.value\n";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "shared.xsh", .data = shared });
    try tmp.dir.writeFile(t.io, .{ .sub_path = "prefix.xsh", .data = "##! Other literal.\n## Other.\nexport const value = 7\n" });
    const key = leaf_cache.Key.init(shared_path, shared, false, 1).?;
    const compare = struct {
        fn run(dir: std.Io.Dir, cwd_path: []const u8, name: []const u8, source: []const u8, domain: ir.ScriptArguments, leaves: *leaf_cache.Cache) !bool {
            // Each iteration owns a wholly different temporary compiler
            // arena; the leaf cache may not retain it or its indices.
            var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
            defer state.deinit();
            const arena = state.allocator();
            try dir.writeFile(std.testing.io, .{ .sub_path = name, .data = source });
            const path = try std.fs.path.join(arena, &.{ cwd_path, name });
            const loaded = (try loader.load(arena, std.testing.io, cwd_path, path, source, null)).loaded;
            const ordinary = try prepareModule(arena, loaded, domain);
            const reused = try prepareModuleWithCheckedLeaves(arena, loaded, domain, leaves);
            try std.testing.expectEqual(std.meta.activeTag(ordinary), std.meta.activeTag(reused));
            if (ordinary == .program) {
                try std.testing.expectEqualDeep(ordinary.program.ir, reused.program.ir);
            } else try std.testing.expectEqualDeep(ordinary.rejected.diagnostics, reused.rejected.diagnostics);
            return reused == .program;
        }
    };
    for ([_][]const u8{ "a.xsh", "b.xsh", "c.xsh", "d.xsh", "e.xsh" }, 0..) |name, i| {
        try t.expect(try compare.run(tmp.dir, cwd, name, if (i == 1) shifted else plugin, .text, &cache));
        try t.expectEqual(i != 0, cache.wasUsed(key));
    }
    const trace = try tmp.dir.readFileAlloc(t.io, "trace.tsv", t.allocator, .limited(64 * 1024));
    defer t.allocator.free(trace);
    var checked: usize = 0;
    var hits: usize = 0;
    var lines = std.mem.splitScalar(u8, trace, '\n');
    while (lines.next()) |line| {
        if (std.mem.indexOf(u8, line, "shared.xsh") == null) continue;
        if (std.mem.indexOf(u8, line, "\tchecked\t") != null) checked += 1;
        if (std.mem.indexOf(u8, line, "\tcheck_hit\t") != null) hits += 1;
    }
    try t.expectEqual(@as(usize, 1), checked);
    try t.expectEqual(@as(usize, 4), hits);

    // An unrelated earlier imported error forces fresh checking of the
    // already valid leaf. An error after a genuine leaf restoration cannot
    // publish a trace hit. Both complete diagnostic structures stay exact.
    try tmp.dir.writeFile(t.io, .{ .sub_path = "badprefix.xsh", .data = "##! Invalid unrelated value.\n## Bad.\nexport let bad: Int = \"wrong\"\n" });
    const prior_failure = "##! A plugin.\nuse badprefix\nuse shared\n## The exported value.\nexport let value: Int = shared.value\n";
    try t.expect(!(try compare.run(tmp.dir, cwd, "prior-failure.xsh", prior_failure, .text, &cache)));
    try t.expect(!cache.wasUsed(key));
    const later_failure = "##! A plugin.\nuse shared\n## The exported value.\nexport let value: Int = \"wrong\"\n";
    try t.expect(!(try compare.run(tmp.dir, cwd, "later-failure.xsh", later_failure, .text, &cache)));
    const after_failures = try tmp.dir.readFileAlloc(t.io, "trace.tsv", t.allocator, .limited(64 * 1024));
    defer t.allocator.free(after_failures);
    try t.expectEqualStrings(trace, after_failures);
    try t.expect(try compare.run(tmp.dir, cwd, "after-failure.xsh", plugin, .text, &cache));
    try t.expect(cache.wasUsed(key));

    const bytes_key = leaf_cache.Key.init(shared_path, shared, true, 1).?;
    try t.expect(try compare.run(tmp.dir, cwd, "bytes.xsh", plugin, .bytes, &cache));
    try t.expect(!cache.wasUsed(bytes_key));
    try t.expect(try compare.run(tmp.dir, cwd, "bytes-again.xsh", plugin, .bytes, &cache));
    try t.expect(cache.wasUsed(bytes_key));

    // The same file as an entry is not an imported User-role fact.
    try t.expect(try compare.run(tmp.dir, cwd, "shared.xsh", shared, .text, &cache));
    try t.expect(!cache.wasUsed(key));

    const changed = "##! Shared value.\n## The shared value.\nexport const value = 43\n";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "shared.xsh", .data = changed });
    const changed_key = leaf_cache.Key.init(shared_path, changed, false, 1).?;
    try t.expect(try compare.run(tmp.dir, cwd, "changed.xsh", plugin, .text, &cache));
    try t.expect(!cache.wasUsed(changed_key));
    try t.expectEqual(@as(i64, 43), cache.peek(changed_key).?[0].int);
    try t.expect(try compare.run(tmp.dir, cwd, "changed-again.xsh", plugin, .text, &cache));
    try t.expect(cache.wasUsed(changed_key));
    const invalid = "export const value = 44\n";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "shared.xsh", .data = invalid });
    const invalid_key = leaf_cache.Key.init(shared_path, invalid, false, 1).?;
    try t.expect(!(try compare.run(tmp.dir, cwd, "invalid.xsh", plugin, .text, &cache)));
    try t.expect(cache.peek(invalid_key) == null);
    const duplicate = "##! Shared value.\n## The shared value.\nexport const value = 42\n## Duplicate.\nexport const value = 43\n";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "shared.xsh", .data = duplicate });
    try t.expect(!(try compare.run(tmp.dir, cwd, "duplicate.xsh", plugin, .text, &cache)));
    try t.expect(cache.peek(leaf_cache.Key.init(shared_path, duplicate, false, 2).?) == null);
    const reserved = "##! Shared value.\n## The shared value.\nexport const value = 42\n## Reserved binding.\nexport const args = 1\n";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "shared.xsh", .data = reserved });
    try t.expect(!(try compare.run(tmp.dir, cwd, "reserved.xsh", plugin, .text, &cache)));
    try t.expect(cache.peek(leaf_cache.Key.init(shared_path, reserved, false, 2).?) == null);
    const composite = "##! Shared value.\n## The shared value.\nexport const value = 20 + 22\n";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "shared.xsh", .data = composite });
    _ = try compare.run(tmp.dir, cwd, "composite.xsh", plugin, .text, &cache);
    try t.expect(cache.peek(leaf_cache.Key.init(shared_path, composite, false, 1).?) == null);
    // Exercise every admitted primitive through actual ordinary vs cached
    // full IR, including private const, near-limit UInt and max Duration.
    const mixed = "##! Mixed literal facts.\nconst hidden = 7\n## Integer.\nexport const integer = 9223372036854775807\n## Large unsigned size.\nexport const size = 8589934591GiB\n## Float.\nexport const number = 1.25\n## Bool.\nexport const flag = true\n## Duration.\nexport const wait_value = 18446744073709551615ms\n";
    const mixed_plugin = "##! Plugin.\nuse mixed\n## Number.\nexport let integer: Int = mixed.integer\n## Size.\nexport let size: UInt = mixed.size\n## Float.\nexport let number: Float = mixed.number\n## Bool.\nexport let flag: Bool = mixed.flag\n## Wait.\nexport let wait_value: Duration = mixed.wait_value\n";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "mixed.xsh", .data = mixed });
    const mixed_path = try std.fs.path.join(t.allocator, &.{ cwd, "mixed.xsh" });
    defer t.allocator.free(mixed_path);
    const mixed_key = leaf_cache.Key.init(mixed_path, mixed, false, 6).?;
    try t.expect(try compare.run(tmp.dir, cwd, "mixed-a.xsh", mixed_plugin, .text, &cache));
    try t.expect(!cache.wasUsed(mixed_key));
    const mixed_rows = cache.peek(mixed_key).?;
    try t.expectEqual(@as(i64, 7), mixed_rows[0].int);
    try t.expectEqual(std.math.maxInt(i64), mixed_rows[1].int);
    try t.expectEqual(@as(u64, 9223372035781033984), mixed_rows[2].uint);
    try t.expectEqual(@as(u64, @bitCast(@as(f64, 1.25))), mixed_rows[3].float_bits);
    try t.expect(mixed_rows[4].boolean);
    try t.expectEqual(std.math.maxInt(u64), mixed_rows[5].duration);
    try t.expect(try compare.run(tmp.dir, cwd, "mixed-b.xsh", mixed_plugin, .text, &cache));
    try t.expect(cache.wasUsed(mixed_key));
    // Negative zero is a unary expression (not an admitted literal row).
    // It must take precisely the uncached route, including any refusal.
    const signed_zero = "##! Other.\n## Zero.\nexport const value = -0.0\n";
    const zero_path = try std.fs.path.join(t.allocator, &.{ cwd, "zero.xsh" });
    defer t.allocator.free(zero_path);
    try tmp.dir.writeFile(t.io, .{ .sub_path = "zero.xsh", .data = signed_zero });
    const zero_plugin = "##! Plugin.\nuse zero\n## Zero.\nexport let value: Float = zero.value\n";
    _ = try compare.run(tmp.dir, cwd, "zero-plugin.xsh", zero_plugin, .text, &cache);
    try t.expect(cache.peek(leaf_cache.Key.init(zero_path, signed_zero, false, 1).?) == null);
    // More than the admission limit of otherwise eligible literal rows:
    // reject before scanning any names and use the unchanged full checker.
    const large = "##! Large literal module.\nconst large_00 = 0\nconst large_01 = 1\nconst large_02 = 2\nconst large_03 = 3\nconst large_04 = 4\nconst large_05 = 5\nconst large_06 = 6\nconst large_07 = 7\nconst large_08 = 8\nconst large_09 = 9\nconst large_10 = 10\nconst large_11 = 11\nconst large_12 = 12\nconst large_13 = 13\nconst large_14 = 14\nconst large_15 = 15\nconst large_16 = 16\nconst large_17 = 17\nconst large_18 = 18\nconst large_19 = 19\nconst large_20 = 20\nconst large_21 = 21\nconst large_22 = 22\nconst large_23 = 23\nconst large_24 = 24\nconst large_25 = 25\nconst large_26 = 26\nconst large_27 = 27\nconst large_28 = 28\nconst large_29 = 29\nconst large_30 = 30\nconst large_31 = 31\n## Exported.\nexport const value = 42\n";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "shared.xsh", .data = large });
    try t.expect(!leaf_cache.admitsLengths(shared_path.len, large.len, 33));
    const before_large = try tmp.dir.readFileAlloc(t.io, "trace.tsv", t.allocator, .limited(64 * 1024));
    defer t.allocator.free(before_large);
    try t.expect(try compare.run(tmp.dir, cwd, "large-a.xsh", plugin, .text, &cache));
    try t.expect(try compare.run(tmp.dir, cwd, "large-b.xsh", plugin, .text, &cache));
    const after_large = try tmp.dir.readFileAlloc(t.io, "trace.tsv", t.allocator, .limited(64 * 1024));
    defer t.allocator.free(after_large);
    try t.expectEqualStrings(before_large, after_large);
    const imports = "##! Shared value.\nuse prefix\n## The shared value.\nexport let value: Int = prefix.value\n";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "shared.xsh", .data = imports });
    try t.expect(try compare.run(tmp.dir, cwd, "imports.xsh", plugin, .text, &cache));
    try t.expect(cache.peek(leaf_cache.Key.init(shared_path, imports, false, 2).?) == null);
}

test "checked imports trace matches the original W9 assertions with native observation" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    const t = std.testing;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(cwd);
    const main_path = try std.fs.path.join(t.allocator, &.{ cwd, "main.xsh" });
    defer t.allocator.free(main_path);
    try tmp.dir.writeFile(t.io, .{ .sub_path = "shared.xsh", .data = "##! Shared value.\n## The shared value.\nexport const value = 42\n" });
    for ([_][]const u8{ "a.xsh", "b.xsh", "c.xsh", "d.xsh", "e.xsh" }) |name| {
        try tmp.dir.writeFile(t.io, .{ .sub_path = name, .data = "##! A plugin.\nuse shared\n## The exported value.\nexport let value: Int = shared.value\n" });
    }
    const main = try std.fmt.allocPrint(t.allocator,
        \\type Plugin = module {{
        \\  export let value: Int
        \\}}
        \\for name in ["a", "b", "c", "d", "e"] {{
        \\  let plugin = module.load(fp"{s}/{{name}}.xsh")?.require(Plugin)?
        \\  print ${{plugin.value}}
        \\}}
        \\
    , .{cwd});
    defer t.allocator.free(main);
    try tmp.dir.writeFile(t.io, .{ .sub_path = "main.xsh", .data = main });
    for ([_]bool{ false, true }) |observed| {
        var arena: std.heap.ArenaAllocator = .init(t.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const trace_name = if (observed) "observed.tsv" else "ordinary.tsv";
        const trace = try std.fs.path.join(gpa, &.{ cwd, trace_name });
        var env = std.process.Environ.Map.init(gpa);
        defer env.deinit();
        try env.put("XSH_MODULE_PATH", cwd);
        try env.put("XSH_W9_CACHE_TRACE", trace);
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        var err: std.Io.Writer.Allocating = .init(gpa);
        defer err.deinit();
        const observation = if (observed) blk: {
            const file = try tmp.dir.createFile(t.io, "observation", .{ .exclusive = true, .read = true });
            errdefer file.close(t.io);
            try tmp.dir.deleteFile(t.io, "observation");
            // Same anonymous preparation observation header as test.expect.
            try file.writeStreamingAll(t.io, eval.preparation_observation_prefix ++ "0");
            break :blk file;
        } else null;
        const status = try runScript(.{
            .gpa = t.allocator,
            .arena = gpa,
            .io = t.io,
            .out = &out.writer,
            .err = &err.writer,
            .path = main_path,
            .args = &.{},
            .env = &env,
            .preparation_observation = observation,
        });
        try t.expectEqual(@as(u8, 0), status);
        try t.expectEqualStrings("42\n42\n42\n42\n42\n", out.written());
        try t.expectEqualStrings("", err.written());
        const rows = try tmp.dir.readFileAlloc(t.io, trace_name, gpa, .limited(64 * 1024));
        var checked: usize = 0;
        var hits: usize = 0;
        var lines = std.mem.splitScalar(u8, rows, '\n');
        while (lines.next()) |row| {
            if (std.mem.indexOf(u8, row, "shared.xsh") == null) continue;
            if (std.mem.indexOf(u8, row, "\tchecked\t") != null) checked += 1;
            if (std.mem.indexOf(u8, row, "\tcheck_hit\t") != null) hits += 1;
        }
        try t.expectEqual(@as(usize, 1), checked);
        try t.expectEqual(@as(usize, 4), hits);
    }
}

test "W9 trace preflight follows the parser boundary and preserves existing paths" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    const t = std.testing;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(cwd);
    const valid = "print \"hello\"\n";
    const check_error = "let n: Int = \"wrong\"\n";
    const parse_error = "let =\n";
    const cases = [_]struct {
        source: []const u8,
        path: enum { absent, fresh, existing, symlink, missing_parent },
        off: bool = false,
        rc: u8,
        diagnostic: []const u8 = "",
    }{
        .{ .source = valid, .path = .absent, .rc = 0 },
        .{ .source = valid, .path = .fresh, .rc = 0 },
        .{ .source = valid, .path = .fresh, .off = true, .rc = 0 },
        .{ .source = check_error, .path = .fresh, .rc = 2, .diagnostic = "check.type-mismatch" },
        .{ .source = parse_error, .path = .fresh, .rc = 2, .diagnostic = "parse.expected-ident" },
        .{ .source = parse_error, .path = .existing, .off = true, .rc = 2, .diagnostic = "parse.expected-ident" },
        .{ .source = valid, .path = .existing, .rc = 101, .diagnostic = "create new XSH_W9_CACHE_TRACE" },
        .{ .source = check_error, .path = .existing, .off = true, .rc = 101, .diagnostic = "create new XSH_W9_CACHE_TRACE" },
        .{ .source = valid, .path = .symlink, .off = true, .rc = 101, .diagnostic = "create new XSH_W9_CACHE_TRACE" },
        .{ .source = valid, .path = .missing_parent, .off = true, .rc = 101, .diagnostic = "create new XSH_W9_CACHE_TRACE" },
    };
    for (cases, 0..) |case, i| {
        var arena: std.heap.ArenaAllocator = .init(t.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const name = try std.fmt.allocPrint(gpa, "case-{d}.xsh", .{i});
        const path = try std.fs.path.join(gpa, &.{ cwd, name });
        try tmp.dir.writeFile(t.io, .{ .sub_path = name, .data = case.source });
        const trace_name = if (case.path == .missing_parent)
            try std.fmt.allocPrint(gpa, "absent-parent-{d}/trace.tsv", .{i})
        else
            try std.fmt.allocPrint(gpa, "trace-{d}.tsv", .{i});
        const trace = try std.fs.path.join(gpa, &.{ cwd, trace_name });
        if (case.path == .existing) try tmp.dir.writeFile(t.io, .{ .sub_path = trace_name, .data = "keep" });
        if (case.path == .symlink) {
            try tmp.dir.writeFile(t.io, .{ .sub_path = "sym-target", .data = "keep" });
            try tmp.dir.symLink(t.io, "sym-target", trace_name, .{});
        }
        var env = std.process.Environ.Map.init(gpa);
        defer env.deinit();
        if (case.path != .absent) try env.put("XSH_W9_CACHE_TRACE", trace);
        if (case.off) try env.put("XSH_PREPARED_CACHE", "off");
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        var err: std.Io.Writer.Allocating = .init(gpa);
        defer err.deinit();
        const rc = try runScript(.{
            .gpa = t.allocator,
            .arena = gpa,
            .io = t.io,
            .out = &out.writer,
            .err = &err.writer,
            .path = path,
            .args = &.{},
            .env = &env,
        });
        try t.expectEqual(case.rc, rc);
        try t.expectEqualStrings(if (rc == 0) "hello\n" else "", out.written());
        if (case.diagnostic.len != 0) try t.expect(std.mem.indexOf(u8, err.written(), case.diagnostic) != null);
        switch (case.path) {
            .existing, .symlink => try t.expectEqualStrings("keep", try tmp.dir.readFileAlloc(t.io, trace_name, gpa, .limited(32))),
            .fresh => if (std.mem.eql(u8, case.source, parse_error)) {
                try t.expectError(error.FileNotFound, tmp.dir.readFileAlloc(t.io, trace_name, gpa, .limited(4096)));
            } else {
                const rows = try tmp.dir.readFileAlloc(t.io, trace_name, gpa, .limited(4096));
                // Scope is the actual shared leaf cache, not a fake root
                // prepared/checked record. No imports, header only.
                try t.expectEqual(@as(usize, 1), std.mem.count(u8, rows, "\n"));
                try t.expect(std.mem.indexOf(u8, rows, "\tcache\t") != null);
            },
            .absent, .missing_parent => try t.expectError(error.FileNotFound, tmp.dir.readFileAlloc(t.io, trace_name, gpa, .limited(4096))),
        }
    }
}

/// Prepares a script and the modules `loader.load` found for it, as one
/// program.
pub fn prepareLoaded(arena: std.mem.Allocator, loaded: loader.Loaded, purpose: Purpose) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!Prepared {
    return prepareLoadedAnalyzed(arena, loaded, purpose, null);
}

test "checking an import closure reuses the AST from import discovery" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "empty.xsh", .data = "" });
    const imported = "##! Calendar answers.\n## Returns the answer.\nexport pure answer() -> Int { 42 }\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib.xsh", .data = imported });
    const cwd = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const entry = "use empty\nuse lib\nassert lib.answer() == 42";
    const loaded = (try loader.load(arena, testing.io, cwd, "main.xsh", entry, null)).loaded;
    try testing.expectEqualStrings(entry ++ "\n\n" ++ imported, loaded.source.text);

    var analysis: Analysis = undefined;
    const prepared = try prepareLoadedAnalyzed(arena, loaded, .run, &analysis);
    if (prepared == .rejected) {
        for (prepared.rejected.diagnostics) |d| std.debug.print("unexpected diagnostic {s}: {s}\n", .{ d.code, d.message });
        return error.TestUnexpectedResult;
    }
    try testing.expectEqual(loaded.parsed[0].program.?.stmts.ptr, analysis.entry.stmts.ptr);
}

/// `prepareLoadedAnalyzed`, whose diagnostics offer the imports that a file lacks.
pub fn prepareImporting(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, cwd: []const u8, loaded: loader.Loaded, purpose: Purpose, analysis: ?*Analysis) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!Prepared {
    return prepareImportingWithCoverage(arena, io, env, cwd, loaded, purpose, analysis, null, null);
}

fn prepareImportingWithCoverage(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, cwd: []const u8, loaded: loader.Loaded, purpose: Purpose, analysis: ?*Analysis, coverage: ?*coverage_sites.Recorder, leaves: ?*leaf_cache.Cache) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!Prepared {
    var prepared = try prepareLoadedWithCoverage(arena, loaded, purpose, analysis, coverage, leaves);
    if (prepared == .rejected) prepared.rejected.diagnostics = try missing_import.offer(arena, io, cwd, env.get("XSH_MODULE_PATH"), loaded, prepared.rejected.diagnostics);
    return prepared;
}

/// The prepared program and analysis borrow `loaded` and objects allocated in
/// `arena`; both backing lifetimes must outlive the returned value.
pub fn prepareLoadedAnalyzed(arena: std.mem.Allocator, loaded: loader.Loaded, purpose: Purpose, analysis: ?*Analysis) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!Prepared {
    return prepareLoadedWithCoverage(arena, loaded, purpose, analysis, null, null);
}

fn prepareLoadedWithCoverage(arena: std.mem.Allocator, loaded: loader.Loaded, purpose: Purpose, analysis: ?*Analysis, coverage: ?*coverage_sites.Recorder, leaves: ?*leaf_cache.Cache) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!Prepared {
    const source = loaded.source;
    var diags: diag.List = .{ .arena = arena };
    const modules = try arena.alloc(check.Module, loaded.files.len);
    const unparsed = try arena.alloc(bool, loaded.files.len);
    @memset(unparsed, false);
    for (loaded.files, source.files, loaded.parsed, modules, 0..) |file, range, parsed, *module, i| {
        const before = diags.items.items.len;
        defer unparsed[i] = diags.items.items.len != before;
        if (file.invalid_utf8_offset) |offset| {
            const start = range.start + offset;
            try diags.add(.{ .phase = 0, .code = "source.invalid-utf8", .message = "source file is not valid UTF-8", .span = .{ .start = start, .end = start }, .label = "invalid UTF-8 starts here" });
            continue;
        }
        const program = parsed.program.?;
        try diags.items.appendSlice(arena, parsed.diagnostics);
        var next_import: usize = 0;
        for (program.stmts) |stmt| {
            if (stmt.kind != .use) continue;
            if (next_import == file.imports.len) break;
            const target = file.imports[next_import];
            next_import += 1;
            if (target == .read_error) try diags.add(.{ .phase = 0, .code = "parse.module-read", .message = "failed to read module", .span = stmt.span, .label = target.read_error });
        }
        module.* = .{ .program = program, .file = file, .entry = i == 0 };
    }
    for (loaded.files, modules) |file, module| {
        if (file.invalid_utf8_offset != null) continue;
        var next_import: usize = 0;
        for (module.program.stmts) |stmt| {
            if (stmt.kind != .use) continue;
            if (next_import == file.imports.len) break;
            const target = file.imports[next_import];
            next_import += 1;
            if (target != .module or !unparsed[target.module] or loaded.files[target.module].invalid_utf8_offset != null) continue;
            const label = try diags.fmt("`{s}` has parse errors", .{loaded.files[target.module].import_path});
            try diags.add(.{ .phase = 0, .code = "parse.module-load", .message = "failed to load module", .span = stmt.span, .label = label });
        }
    }
    if (diags.has()) {
        for (loaded.files, modules) |file, *module| {
            if (file.invalid_utf8_offset != null) continue;
            for (module.program.place_assignments) |span| {
                try diags.add(.{ .code = "zxsh.unsupported", .message = "assignment whose target type could not be checked is not supported by zxsh yet", .span = span, .label = "unsupported" });
            }
        }
        return .{ .rejected = .{ .source = source, .diagnostics = diags.ordered() } };
    }
    // A cold entry that reaches the checker claims its requested trace
    // before any checking or runtime action. Parse/project failures and
    // actual prepared-image hits never pass this boundary.
    if (leaves) |cache| if (purpose == .run) {
        cache.openTrace() catch |failure| {
            cache.trace_failure = @errorName(failure);
            return error.VerificationFailed;
        };
    };
    if (purpose == .tests) {
        for (modules[0].program.stmts) |stmt| {
            if (stmt.kind == .func and legacyTestProc(stmt.kind.func)) {
                try diags.add(.{
                    .code = "check.legacy-test-proc",
                    .message = "legacy native test proc requires migration: replace its signature with `test NAME { |ctx| ... }`; extract callable shared work into an ordinary helper",
                    .span = stmt.span,
                    .label = "keep the exact declared name to preserve the test ID",
                });
            }
            if (testTopLevelAllowed(stmt)) continue;
            const message = "test files cannot run top-level commands, mutation, or control flow";
            try diags.add(.{ .code = "check.test-top-level", .message = message, .span = stmt.span, .label = "not allowed at test file top level" });
        }
        if (diags.has()) return .{ .rejected = .{ .source = source, .diagnostics = diags.ordered() } };
    }
    if (purpose == .module) {
        for (modules) |module| for (module.program.stmts) |stmt| {
            if (stmt.kind == .func and stmt.kind.func.signal != null) {
                const message = "invalid dynamic module top-level statement";
                try diags.add(.{ .code = "check.signal-hook-module", .message = message, .span = stmt.span, .label = message });
                continue;
            }
            const allowed = switch (stmt.kind) {
                .let => |binding| !binding.mutable,
                .func => |function| !function.cli,
                .use, .type_decl => true,
                else => false,
            };
            if (allowed) continue;
            const message = "invalid dynamic module top-level statement";
            try diags.add(.{ .code = "check.module-top-level", .message = message, .span = stmt.span, .label = message });
        };
        if (diags.has()) return .{ .rejected = .{ .source = source, .diagnostics = diags.ordered() } };
        for (modules) |module| for (module.program.stmts) |stmt| {
            if (stmt.kind != .let) continue;
            const value = stmt.kind.let.value;
            if (literalInitializer(value) or aliasCandidate(value) or scriptPathInitializer(value) != null or moduleInitializer(value, null) or importedInitializer(module, value, null) or localInitializer(module, value, null)) continue;
            try unsupportedInitializer(&diags, value);
        };
        if (diags.has()) return .{ .rejected = .{ .source = source, .diagnostics = diags.ordered() } };
    }
    const check_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    var facts = try check.checkWithLeaves(arena, source, modules, loaded.order, loaded.expr_count, &diags, purpose, leaves);
    if (prep_profile.current.active) {
        prep_profile.current.check_cpu_ns += prep_profile.cpuNs() -| check_start;
        prep_profile.current.funcs = facts.funcs.len;
        prep_profile.current.rss_after_check_kib = prep_profile.currentRssKib();
    }
    if (diags.has()) {
        _ = diags.ordered();
        try missing_import.note(arena, source, diags.items.items);
        return .{ .rejected = .{ .source = source, .diagnostics = diags.items.items, .analysis = .{ .entry = modules[0].program, .facts = facts, .loaded = loaded } } };
    }
    if (purpose != .check and purpose != .lint and purpose != .lint_dead_code and facts.reveals.count() != 0) {
        const reveal = facts.reveals.values()[0];
        const message = "`reveal_type` is available only through `xsht check`";
        try diags.add(.{ .code = "check.reveal-type", .message = message, .span = reveal.call_span, .label = message });
        return .{ .rejected = .{ .source = source, .diagnostics = diags.ordered(), .analysis = .{ .entry = modules[0].program, .facts = facts, .loaded = loaded } } };
    }
    if (purpose == .module) {
        for (modules) |module| for (module.program.stmts) |stmt| {
            if (stmt.kind != .let or literalInitializer(stmt.kind.let.value)) continue;
            const value = stmt.kind.let.value;
            if (moduleInitializer(value, &facts) or importedInitializer(module, value, &facts) or localInitializer(module, value, &facts) or materialAliasInitializer(value, &facts)) continue;
            if (scriptPathInitializer(value)) |operand| {
                if (facts.builtins[value.id] == .path_display and facts.builtins[operand.id] == .process_script_path) continue;
            }
            const bound = facts.bindings.get(stmt) orelse null;
            if (bound == null or bound.? != .callable) try unsupportedInitializer(&diags, stmt.kind.let.value);
        };
        if (diags.has()) return .{ .rejected = .{ .source = source, .diagnostics = diags.ordered(), .analysis = .{ .entry = modules[0].program, .facts = facts, .loaded = loaded } } };
    }
    if (purpose == .module) facts.main = null;
    // Checked reveal directives are observation-only. Build their diagnostic
    // proof after the checker has accepted the program, but preserve any real
    // lower/verify error rather than replacing its reason with the directive.
    const reveal_observation = if (purpose == .check and facts.reveals.count() != 0) blk: {
        const reveal = @import("nested_reveal.zig");
        const views = try arena.alloc(reveal.Module, modules.len);
        for (modules, views) |module, *view| view.* = .{ .statements = module.program.stmts };
        const sites = try arena.alloc(reveal.Reveal, facts.reveals.count());
        for (facts.reveals.keys(), facts.reveals.values(), sites) |id, value, *site| site.* = .{
            .id = id,
            .call = value.call_span,
            .argument = value.argument_span,
            .type_name = value.type_name,
        };
        break :blk try reveal.observe(arena, source, views, loaded.order, sites);
    } else @import("nested_reveal.zig").Observation{};
    const lower_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    const lowered = lower.lowerWithCoverage(arena, source, modules, loaded.order, &facts, &diags, purpose == .module, coverage) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Reported => {
            const shown = if (reveal_observation.notes.len != 0)
                try std.mem.concat(arena, diag.Diagnostic, &.{ reveal_observation.notes, diags.ordered() })
            else
                diags.ordered();
            return .{ .rejected = .{ .source = source, .diagnostics = shown, .analysis = .{ .entry = modules[0].program, .facts = facts, .loaded = loaded } } };
        },
    };
    if (prep_profile.current.active) {
        prep_profile.current.lower_cpu_ns += prep_profile.cpuNs() -| lower_start;
        prep_profile.current.ir_insts = lowered.code.len;
        prep_profile.current.ir_types = lowered.types.len;
        prep_profile.current.ir_strings = lowered.strings.len;
        prep_profile.current.ir_spans = lowered.spans.len;
        prep_profile.current.ir_extra = lowered.extra.len;
        prep_profile.current.rss_after_lower_kib = prep_profile.currentRssKib();
    }
    if (lowered.requiresModuleOrigins() and !loaded.originsMatch(lowered.module_origins)) return error.VerificationFailed;
    const verify_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    // The arena never returns freed memory, so the verifier's scratch comes from its own pages.
    switch (try verify.verify(std.heap.page_allocator, lowered)) {
        .ok => {},
        .failed => |f| {
            std.log.err("indexed program failed verification: function {d}, instruction {d}: {s}", .{ f.function, f.inst, f.reason });
            return error.VerificationFailed;
        },
    }
    if (prep_profile.current.active) {
        prep_profile.current.verify_cpu_ns += prep_profile.cpuNs() -| verify_start;
        prep_profile.current.rss_after_verify_kib = prep_profile.currentRssKib();
    }
    if (reveal_observation.blocker) |blocker| {
        return .{ .rejected = .{
            .source = source,
            .diagnostics = try std.mem.concat(arena, diag.Diagnostic, &.{ reveal_observation.notes, &.{blocker} }),
            .analysis = .{ .entry = modules[0].program, .facts = facts, .loaded = loaded },
        } };
    }
    const reveal_count = if (purpose == .check) reveal_observation.notes.len else facts.reveals.count();
    const notes = try arena.alloc(diag.Diagnostic, reveal_count + facts.dead_code.len);
    if (purpose == .check) {
        @memcpy(notes[0..reveal_observation.notes.len], reveal_observation.notes);
    } else for (facts.reveals.values(), notes[0..reveal_count]) |reveal, *note| {
        note.* = .{
            .severity = .note,
            .code = "check.reveal-type",
            .message = try diags.fmt("revealed type: {s}", .{reveal.type_name}),
            .span = reveal.argument_span,
            .label = "expression has this type",
        };
    }
    for (facts.dead_code, notes[reveal_count..]) |span, *note| note.* = .{
        .severity = .warn,
        .code = "lint.dead-code",
        .message = "unreachable code",
        .span = span,
        .label = "this statement can never execute",
    };
    if (analysis) |target| target.* = .{ .entry = modules[0].program, .facts = facts, .loaded = loaded };
    if (leaves) |cache| if (purpose == .module) try check.publishCheckedLeaves(cache, modules, &facts, purpose.module);
    return .{ .program = .{ .source = source, .ir = lowered, .notes = notes } };
}

fn legacyTestProc(func: *const ast.Func) bool {
    if (func.kind != .proc or !std.mem.startsWith(u8, func.name, "test_")) return false;
    const ret = func.ret orelse return false;
    if (!std.mem.eql(u8, ret.name, "Result") or ret.optional or ret.module != null or ret.args.len == 0 or !std.mem.eql(u8, ret.args[0].name, "Unit") or ret.args[0].optional) return false;
    if (func.params.len == 0) return true;
    if (func.params.len != 1 or func.params[0].rest or func.params[0].default != null) return false;
    const ty = func.params[0].ty orelse return false;
    return std.mem.eql(u8, ty.name, "TestContext") and !ty.optional and ty.module == null;
}

fn literalInitializer(value: *const ast.Expr) bool {
    return switch (value.kind) {
        .int, .uint, .float, .duration, .regex, .string, .path, .bytes, .boolean, .null => true,
        .list => |items| for (items) |item| {
            if (!literalInitializer(item)) break false;
        } else true,
        .record => |fields| for (fields) |field| {
            if (!literalInitializer(field.value)) break false;
        } else true,
        else => false,
    };
}

fn scriptPathInitializer(value: *const ast.Expr) ?*const ast.Expr {
    if (value.kind != .method) return null;
    const display = value.kind.method;
    if (!std.mem.eql(u8, display.name, "display") or display.receiver.kind != .@"try") return null;
    const operand = display.receiver.kind.@"try";
    if (operand.kind != .method) return null;
    const method = operand.kind.method;
    if (method.receiver.kind != .name or !std.mem.eql(u8, method.receiver.kind.name, "process")) return null;
    return if (std.mem.eql(u8, method.name, "script_path")) operand else null;
}

fn moduleInitializer(value: *const ast.Expr, facts: ?*const check.Facts) bool {
    var call = switch (value.kind) {
        .@"try" => |operand| operand,
        .field => |field| if (field.access == .guarded) field.target else return false,
        else => return false,
    };
    if (call.kind != .method) return false;
    const method = call.kind.method;
    if (value.kind == .@"try" and method.receiver.kind == .path and method.args.len == 0 and
        method.named.len == 0 and std.mem.eql(u8, method.name, "read_text"))
    {
        return if (facts) |resolved| resolved.builtins[call.id] == .path_read_text else true;
    }
    if (std.mem.eql(u8, call.kind.method.name, "require")) {
        if (facts) |resolved| if (resolved.builtins[call.id] != .module_check) return false;
        const receiver = call.kind.method.receiver;
        if (receiver.kind != .@"try") return false;
        call = receiver.kind.@"try";
        if (call.kind != .method) return false;
    } else if (value.kind == .field) return false;
    const load = call.kind.method;
    if (load.receiver.kind != .name or !std.mem.eql(u8, load.receiver.kind.name, "module") or
        !std.mem.eql(u8, load.name, "load") or load.args.len != 1 or load.named.len != 0) return false;
    if (facts) |resolved| if (resolved.builtins[call.id] != .module_load) return false;
    return switch (load.args[0].kind) {
        .path => true,
        .fpath => |parts| for (parts) |part| {
            if (part != .text) break false;
        } else true,
        else => false,
    };
}

fn localInitializer(module: check.Module, value: *const ast.Expr, facts: ?*const check.Facts) bool {
    if (value.kind != .call) return false;
    const call = value.kind.call;
    if (call.args.len != 0 or call.named.len != 0) return false;
    for (module.program.stmts) |stmt| {
        if (stmt.kind != .func) continue;
        const decl = stmt.kind.func;
        if (decl.kind != .pure or decl.params.len != 0 or !std.mem.eql(u8, decl.name, call.callee)) continue;
        const resolved = facts orelse return true;
        const index = resolved.calls[value.id];
        return index < resolved.funcs.len and resolved.funcs[index].decl == decl;
    }
    return false;
}

fn importedInitializer(module: check.Module, value: *const ast.Expr, facts: ?*const check.Facts) bool {
    if (value.kind != .method) return false;
    const method = value.kind.method;
    if (method.receiver.kind != .name or method.args.len != 0 or method.named.len != 0) return false;
    var next: usize = 0;
    for (module.program.stmts) |stmt| {
        if (stmt.kind != .use) continue;
        if (next == module.file.imports.len) return false;
        const target = module.file.imports[next];
        next += 1;
        if (target != .module or !std.mem.eql(u8, stmt.kind.use.alias, method.receiver.kind.name)) continue;
        const resolved = facts orelse return true;
        const index = resolved.calls[value.id];
        if (resolved.builtins[value.id] != .module_call or index >= resolved.funcs.len) return false;
        const function = resolved.funcs[index];
        return function.module == target.module and function.decl.exported and function.decl.kind == .pure and
            function.decl.params.len == 0 and std.mem.eql(u8, function.decl.name, method.name);
    }
    return false;
}

// Every module's top level was checked to contain immutable bindings only.
// Admit an actual checked scalar data read, not arbitrary field evaluation
// (e.g. a host namespace access or a loaded module's getter).
fn materialAliasInitializer(value: *const ast.Expr, facts: *const check.Facts) bool {
    switch (value.kind) {
        .name => {},
        .field => |field| if (field.access != .direct or facts.builtins[value.id] != .module_member) return false,
        else => return false,
    }
    const ty = facts.types[value.id];
    switch (facts.table.view().present(ty)) {
        .int, .uint, .float, .duration, .bool, .str, .bytes, .path, .rel_path, .regex, .digest => {},
        else => return false,
    }
    return switch (facts.refs[value.id]) {
        .global => |index| index < facts.globals.items.len and facts.globals.items[index] == ty,
        .constant => |index| index < facts.constants.items.len,
        else => false,
    };
}

fn aliasCandidate(value: *const ast.Expr) bool {
    return value.kind == .name or value.kind == .field;
}

fn unsupportedInitializer(diags: *diag.List, value: *const ast.Expr) error{OutOfMemory}!void {
    try diags.add(.{ .code = "zxsh.unsupported", .message = "this dynamic module initializer is not supported by zxsh yet", .span = value.span, .label = "unsupported" });
}

fn testTopLevelAllowed(stmt: *const ast.Stmt) bool {
    return switch (stmt.kind) {
        .let => |l| !l.mutable,
        .func => |f| !f.cli,
        .use, .type_decl => true,
        else => false,
    };
}

/// Prepares the script to run. Like Rust XSH, an explicit help request or a
/// `# xsh: selected-cli` entry is first prepared as a projection of its
/// signature CLI; the whole script is prepared when the projection does not
/// apply, does not check, or does not answer the arguments.
fn prepareEntry(options: Options, text: []const u8, leaves: ?*leaf_cache.Cache) error{ OutOfMemory, SourceTooLarge, VerificationFailed }!ScriptPreparation {
    const arena = options.arena;
    const selected_cli = cli_projection.selectedCli(text);
    const help_requested = options.args.len != 0 and cli.isHelpWord(options.args[options.args.len - 1]);
    if (!selected_cli and !help_requested) return prepareInvocation(options, text, leaves);
    const interface_text = try cli_projection.project(arena, options.path, text, if (selected_cli) .interface else .declared_help) orelse
        return prepareInvocation(options, text, leaves);
    const interface = try prepareScript(arena, options.io, options.env, options.path, interface_text, .run);
    const program = if (interface == .prepared and interface.prepared == .program) interface.prepared.program.ir else return prepareInvocation(options, text, leaves);
    if (program.cli == null) return prepareInvocation(options, text, leaves);
    if (cli.requestsDeclaredHelp(program.cli_entries, options.args)) return interface;
    if (selected_cli) {
        var discard: std.Io.Writer.Discarding = .init(&.{});
        const routing = cli.route(arena, program.cli.?, program.cli_entries, program.cli_description, options.path, options.args, &discard.writer, &discard.writer) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.WriteFailed => return prepareInvocation(options, text, leaves),
        };
        if (routing == .selected) {
            const path = program.cli_entries[routing.selected.index].path;
            if (try cli_projection.project(arena, options.path, text, .{ .command = path })) |command_text| {
                return prepareInvocation(options, command_text, leaves);
            }
        }
    }
    return prepareInvocation(options, text, leaves);
}

fn persistentCacheRequested(env: *const std.process.Environ.Map) bool {
    if (env.get("XSH_PREPARED_CACHE_RECEIPT") != null) return true;
    const mode = env.get("XSH_PREPARED_CACHE") orelse return false;
    // Check intent, not resolveCacheDir's allocation-dependent success.
    return std.Io.Dir.path.isAbsolute(mode) or std.mem.eql(u8, mode, "on") or
        std.mem.eql(u8, mode, "1") or std.mem.eql(u8, mode, "true");
}

pub fn runScript(initial: Options) !u8 {
    var options = initial;
    const child_coverage = @import("coverage_child_run.zig");
    const coverage_wire = @import("coverage_child_wire.zig");
    const child_plan = @import("coverage_child_plan.zig");
    const child_events = @import("coverage_child_events.zig");
    const ChildTrace = @import("xsht_trace.zig").Trace;
    const coverage_dir = initial.env.get(coverage_wire.env_name);
    const counted_dir = initial.env.get(coverage_wire.counted_env_name);
    var coverage_environment: ?std.process.Environ.Map = null;
    defer if (coverage_environment) |*env| env.deinit();
    if (coverage_dir != null) {
        coverage_environment = try initial.env.clone(initial.gpa);
        _ = coverage_environment.?.orderedRemove(coverage_wire.env_name);
        _ = coverage_environment.?.orderedRemove(coverage_wire.counted_env_name);
        options.env = &coverage_environment.?;
    }
    var decision_recorder: coverage_sites.ChildRecorder = .{};
    var coverage_preparation: CoveragePreparation = .{ .recorder = .{
        .child = if (coverage_dir != null) &decision_recorder else null,
    } };
    prep_profile.begin(options.env);
    const run_cpu_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
    const run_wall_start = if (prep_profile.current.active) prep_profile.wallNs() else 0;
    defer prep_profile.finish(run_cpu_start, run_wall_start);
    defer if (options.preparation_observation) |file| file.close(options.io);
    if (options.preparation_observation) |file| {
        if (std.c.fcntl(file.handle, std.c.F.SETFD, @as(c_int, std.c.FD_CLOEXEC)) < 0) {
            return error.PreparationObservationDescriptor;
        }
    }
    const w = options.err;
    const text = std.Io.Dir.cwd().readFileAlloc(options.io, options.path, options.arena, .limited(max_source_bytes)) catch |err| {
        try w.print("err: cannot read script {s}: {s}\n", .{ options.path, @errorName(err) });
        try w.flush();
        return 2;
    };
    // Ordinary cold entry and explicit disabled persistence only. Neither
    // selected CLI preparation, coverage, profiling, fakes nor an admitted
    // persistent/receipt route is changed by this independent cache.
    const ordinary_leaves = @import("builtin").os.tag == .linux and !prep_profile.current.active and
        options.linux_fake == null and options.unix_fake == null and coverage_dir == null and
        !persistentCacheRequested(options.env) and
        !cli_projection.selectedCli(text) and !(options.args.len != 0 and cli.isHelpWord(options.args[options.args.len - 1]));
    var leaves = if (ordinary_leaves) leaf_cache.Cache.init(options.gpa, options.io, options.env.get("XSH_W9_CACHE_TRACE")) else null;
    defer if (leaves) |*cache| cache.deinit();
    const preparation = if (coverage_dir != null)
        prepareCached(options.arena, options.io, options.env, options.path, text, .run, null, null, &coverage_preparation, null)
    else
        prepareEntry(options, text, if (leaves) |*cache| cache else null);
    const prepared = preparation catch |err| switch (err) {
        error.VerificationFailed => {
            if (leaves) |cache| if (cache.trace_failure) |reason| {
                try w.print("err: create new XSH_W9_CACHE_TRACE file {s}: {s}\n", .{ options.env.get("XSH_W9_CACHE_TRACE").?, reason });
                try w.flush();
                return 101;
            };
            try w.writeAll("err: zxsh internal error: the indexed program failed verification\n");
            try w.flush();
            return 70;
        },
        else => |e| return e,
    };
    const script = switch (prepared) {
        .project_error => |message| {
            try w.print("xsh: {s}\n", .{message});
            try w.flush();
            return 2;
        },
        .prepared => |script| script,
    };
    switch (script) {
        .rejected => |r| {
            if (options.preparation_observation) |file| {
                if (try r.unsupportedReasons(options.arena)) |reason| {
                    try eval.markPreparationRefusal(options.io, file, reason);
                    if (options.brief_preparation_refusal) return 2;
                }
            }
            try diag.renderAll(w, r.source, r.diagnostics);
            try w.flush();
            return 2;
        },
        .program => |p| {
            // A cache only saves work, so a run that names a directory for one
            // goes on without it. A run that is watched for what ZXSH lacks says so.
            if (options.preparation_observation) |file| if (options.env.get("XSH_PREPARED_CACHE")) |path| if (std.fs.path.isAbsolute(path)) {
                const reason = "prepared image caching is not supported by zxsh yet";
                try eval.markPreparationRefusal(options.io, file, reason);
                if (options.brief_preparation_refusal) return 2;
                try w.print("err[zxsh.unsupported]: {s}\n", .{reason});
                try w.flush();
                return 2;
            };
            const types: ir.types.View = .{ .descs = p.ir.types };
            if (types.item(p.ir.global_types[0]) != .bytes) {
                for (options.args, options.arg_number_start..) |arg, number| {
                    if (std.unicode.utf8ValidateSlice(arg)) continue;
                    try w.print("xsh: argument {d} is not valid UTF-8\n", .{number});
                    try w.flush();
                    return 2;
                }
            }
            var rich_plan: ?child_plan.Plan = null;
            // Worker events are serialized by the Trace mutex, but ordinary
            // evaluator code can still allocate from options.arena while the
            // workers run. Give the receipt its own exclusively traced arena.
            var events_storage: ?std.heap.ArenaAllocator = null;
            defer if (events_storage) |*storage| storage.deinit();
            var events: ?child_events.Events = null;
            var child_trace: ?ChildTrace = null;
            defer if (child_trace) |*trace| trace.output.deinit();
            const captured = if (coverage_dir) |dir| blk: {
                if (dir.len == 0) {
                    try w.writeAll("err[zxsh.unsupported]: empty child coverage trace directory\n");
                    try w.flush();
                    return 2;
                }
                const loaded = coverage_preparation.loaded orelse return error.UnsupportedCoverage;
                break :blk child_coverage.Capture.init(options.arena, loaded, p.ir, &coverage_preparation.recorder) catch |failure| switch (failure) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => {
                        rich_plan = child_plan.Plan.init(options.arena, loaded, p.ir, &coverage_preparation.recorder) catch |reason| switch (reason) {
                            error.OutOfMemory => return error.OutOfMemory,
                            else => {
                                try w.writeAll("err[zxsh.unsupported]: child coverage requires verified source and decision sites\n");
                                try w.flush();
                                return 2;
                            },
                        };
                        if (loaded.source.text.ptr != p.source.text.ptr or loaded.source.text.len != p.source.text.len or
                            loaded.source.files.ptr != p.source.files.ptr or loaded.source.files.len != p.source.files.len)
                            return error.UnsupportedCoverage;
                        events_storage = .init(std.heap.smp_allocator);
                        const event_arena = events_storage.?.allocator();
                        events = try child_events.Events.init(event_arena, p.source, child_events.Mode.select(dir, counted_dir));
                        child_trace = .{
                            .io = options.io,
                            .cwd = "",
                            .output = .init(event_arena),
                            .limit = 0,
                            .format = .jsonl,
                            .raw = false,
                            .coverage = &events.?,
                        };
                        child_trace.?.script = try child_trace.?.begin("script.enter", "script", null, p.source, rich_plan.?.entry, null, .none);
                        break :blk null;
                    },
                };
            } else null;
            const executable = std.process.executablePathAlloc(options.io, options.arena) catch "zxsh";
            const eval_start = if (prep_profile.current.active) prep_profile.cpuNs() else 0;
            const status = try eval.run(options.arena, .{
                .gpa = options.gpa,
                .io = options.io,
                .out = options.out,
                .err = options.err,
                .trace = if (child_trace) |*trace| trace else null,
                .child_coverage = if (rich_plan) |*plan| plan else null,
                .test_coverage = if (captured) |coverage| .{
                    .code = p.ir.code,
                    .bits = coverage.bits,
                    .source_pc_mask = coverage.mask,
                    .source_counts = coverage.counts,
                } else null,
                .executable = executable,
                .script_path = options.path,
                .args = options.args,
                .env = options.env,
                .stdout_file = options.stdout_file,
                .stderr_file = options.stderr_file,
                .stdin_closed = options.stdin_closed,
                .stderr_closed = options.stderr_closed,
                .checked_stdout = options.checked_stdout,
                .preparation_observation = options.preparation_observation,
                .source = p.source,
                .compile_module = prepareModule,
                .compile_checked_module = prepareModuleWithCheckedLeaves,
                .checked_leaves = if (leaves) |*cache| cache else null,
                // Preserve preparation-profile scope and injected fixture
                // behavior. A normal script opts in through its original env.
                .cache_module_images = !prep_profile.current.active and options.linux_fake == null and options.unix_fake == null,
                .linux_fake = options.linux_fake,
                .unix_fake = options.unix_fake,
            }, p.ir);
            if (prep_profile.current.active) {
                prep_profile.current.eval_cpu_ns += prep_profile.cpuNs() -| eval_start;
                prep_profile.current.rss_after_eval_kib = prep_profile.currentRssKib();
            }
            if (captured) |coverage| coverage.publish(options.arena, options.io, coverage_dir.?) catch |failure| {
                try w.print("err: failed to publish child coverage: {s}\n", .{@errorName(failure)});
                try w.flush();
                return 4;
            };
            if (child_trace) |*trace| {
                _ = child_plan.finishAndPublish(options.arena, coverage_dir.?, &events.?, trace, rich_plan.?.entry, status) catch |failure| {
                    try w.print("err: failed to publish child coverage: {s}\n", .{@errorName(failure)});
                    try w.flush();
                    // A receipt failure must not turn a failed script into a
                    // success or replace its already meaningful exit status.
                    return if (status != 0) status else 4;
                };
            }
            return status;
        },
    }
}

test "checked nested reveal rejects preparation without losing real diagnostics" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    const cases = [_]struct {
        source: []const u8,
        rejected: bool,
        reason: []const u8 = "",
        note: []const u8 = "",
        primary: source_mod.Span = .{ .start = 0, .end = 0 },
        secondary: source_mod.Span = .{ .start = 0, .end = 0 },
    }{
        .{ .source = "if true { reveal_type(1) }\n", .rejected = true, .reason = "compact.indexed-build", .note = "indexed IR could not encode `top_level_boundary_blocker`", .primary = .{ .start = 0, .end = 26 }, .secondary = .{ .start = 10, .end = 24 } },
        .{ .source = "proc go() { reveal_type(1) }\n", .rejected = true, .reason = "compact.indexed-build", .note = "this function cannot be compiled yet: call `reveal_type`", .primary = .{ .start = 12, .end = 23 }, .secondary = .{ .start = 12, .end = 26 } },
        .{ .source = "let value = reveal_type(1)\n", .rejected = true, .reason = "compact.indexed-build", .note = "indexed IR could not encode `top_level_boundary_blocker`", .primary = .{ .start = 0, .end = 27 }, .secondary = .{ .start = 12, .end = 26 } },
        .{ .source = "if true { reveal_type(1) }\nlet value: Int = \"wrong\"\n", .rejected = true, .reason = "check.type-mismatch" },
        .{ .source = "if true { reveal_type() }\n", .rejected = true, .reason = "check.arity" },
        .{ .source = "reveal_type(reveal_type(1))\n", .rejected = false },
        .{ .source = "let n = [1, 2]\nreveal_type(n)\n", .rejected = false },
        .{ .source = "# reveal_type(1)\nprint \"reveal_type(1)\"\n", .rejected = false },
    };
    for (cases) |case| {
        const prepared = try prepare(arena, "main.xsh", case.source, .check);
        try std.testing.expectEqual(case.rejected, prepared == .rejected);
        if (!case.rejected) continue;
        const diagnostics = prepared.rejected.diagnostics;
        if (case.note.len != 0) {
            try std.testing.expectEqual(@as(usize, 2), diagnostics.len);
            try std.testing.expectEqualStrings("check.reveal-type", diagnostics[0].code);
            try std.testing.expectEqualStrings("revealed type: Int", diagnostics[0].message);
            try std.testing.expectEqualStrings(case.reason, diagnostics[1].code);
            try std.testing.expectEqualStrings(case.note, diagnostics[1].note.?);
            try std.testing.expectEqual(case.primary, diagnostics[1].span);
            try std.testing.expectEqual(case.secondary, diagnostics[1].secondary[0].span);
        } else {
            try std.testing.expectEqual(@as(usize, 1), diagnostics.len);
            try std.testing.expectEqualStrings(case.reason, diagnostics[0].code);
        }
    }
}

test "counted child source plan refuses foreign PCs and definitions" {
    const testing = std.testing;
    const ChildPlan = @import("coverage_child_plan.zig").Plan;
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var env: std.process.Environ.Map = .init(testing.allocator);
    defer env.deinit();
    var sidecar: coverage_sites.ChildRecorder = .{};
    var coverage: CoveragePreparation = .{ .recorder = .{ .child = &sidecar } };
    const raw = @embedFile("coverage-child-wire-fixture/child.xsh.txt");
    const result = try prepareCached(arena, testing.io, &env, "counted-coverage-child.xsh", raw, .run, null, &.{}, &coverage, null);
    const program = switch (result) {
        .prepared => |prepared| switch (prepared) {
            .program => |ready| ready.ir,
            else => return error.TestUnexpectedResult,
        },
        else => return error.TestUnexpectedResult,
    };
    const loaded = coverage.loaded orelse return error.TestUnexpectedResult;
    const plan = try ChildPlan.init(arena, loaded, program, &coverage.recorder);
    try testing.expect(plan.bound(program));
    try testing.expect(sidecar.decisions.items.len > 1);
    try testing.expect(sidecar.definitions.items.len != 0);
    try testing.expect(program.trace_stages.len != 0);

    var foreign = program;
    foreign.code = try arena.dupe(ir.Inst, program.code);
    try testing.expect(!plan.bound(foreign));
    foreign = program;
    foreign.code = program.code[0 .. program.code.len - 1];
    try testing.expect(!plan.bound(foreign));

    // Change only the untrusted shared source-site record; the rich
    // lowering sidecar independently binds the actual original dispatch.
    const original_sites = try arena.dupe(coverage_sites.Site, coverage.recorder.sites.items);
    const statement_index = for (original_sites, 0..) |record, index| {
        if (record.kind == .statement) break index;
    } else return error.TestUnexpectedResult;
    const other_pc = for (0..program.code.len) |pc| {
        const used = for (original_sites) |record| {
            if (record.pc == pc) break true;
        } else false;
        if (!used) break @as(u32, @intCast(pc));
    } else return error.TestUnexpectedResult;
    coverage.recorder.sites.items[statement_index].span.end -= 1;
    try testing.expectError(error.UnsupportedCoverage, ChildPlan.init(arena, loaded, program, &coverage.recorder));
    @memcpy(coverage.recorder.sites.items, original_sites);
    coverage.recorder.sites.items[statement_index].pc = other_pc;
    try testing.expectError(error.UnsupportedCoverage, ChildPlan.init(arena, loaded, program, &coverage.recorder));
    @memcpy(coverage.recorder.sites.items, original_sites);

    const site = sidecar.decisions.items[0];
    sidecar.decisions.items[0].pc = @intCast(program.code.len);
    try testing.expectError(error.UnsupportedCoverage, ChildPlan.init(arena, loaded, program, &coverage.recorder));
    sidecar.decisions.items[0] = site;
    sidecar.decisions.items[0].span.end -= 1;
    try testing.expectError(error.UnsupportedCoverage, ChildPlan.init(arena, loaded, program, &coverage.recorder));
    sidecar.decisions.items[0] = site;

    const declaration = sidecar.definitions.items[0];
    sidecar.definitions.items[0].function = ir.none;
    try testing.expectError(error.UnsupportedCoverage, ChildPlan.init(arena, loaded, program, &coverage.recorder));
    sidecar.definitions.items[0] = declaration;

    foreign = program;
    const stages = try arena.dupe(ir.TraceStage, program.trace_stages);
    stages[0].span = ir.none;
    foreign.trace_stages = stages;
    try testing.expect(!plan.bound(foreign));
    try testing.expectError(error.UnsupportedCoverage, ChildPlan.init(arena, loaded, foreign, &coverage.recorder));
    try testing.expect((try ChildPlan.init(arena, loaded, program, &coverage.recorder)).bound(program));
}
