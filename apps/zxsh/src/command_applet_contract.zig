//! Load the checked CLI contract for a command-signature applet without
//! evaluating it.
const std = @import("std");
const zxsh = @import("zxsh.zig");
const arguments = @import("command_applet_arguments.zig");

const Allocator = std.mem.Allocator;
const Text = []const u8;
pub const Contract = arguments.Contract;
pub const ArgumentResult = arguments.Result;
pub const nul_path_message = "applet path contains an embedded NUL byte";

pub const LoadResult = union(enum) {
    contract: Contract,
    /// A checked source/config refusal matching the reference loader's
    /// category, with the applet path included.
    rejected: Text,
    /// Native parser/checker/lowering coverage or parser-domain gap; the
    /// caller must refuse qualification, never report it as a pass.
    unsupported: Text,
};

fn reject(arena: Allocator, path: Text, message: Text) !LoadResult {
    return .{ .rejected = try std.fmt.allocPrint(arena, "{s}: {s}", .{ path, message }) };
}

fn unsupported(arena: Allocator, path: Text, message: Text) !LoadResult {
    return .{ .unsupported = try std.fmt.allocPrint(arena, "{s}: {s}", .{ path, message }) };
}

fn optionalTextEqual(left: ?Text, right: ?Text) bool {
    if (left == null or right == null) return left == null and right == null;
    return std.mem.eql(u8, left.?, right.?);
}

fn readFailure(arena: Allocator, path: Text, err: anyerror) Allocator.Error!LoadResult {
    return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.FileNotFound => reject(arena, path, "No such file or directory (os error 2)"),
        error.AccessDenied, error.PermissionDenied => reject(arena, path, "Permission denied (os error 13)"),
        else => unsupported(arena, path, @errorName(err)),
    };
}

/// The caller resolves `path` relative to the actual signature config
/// directory and supplies the same module-path environment as normal
/// checked source. Open only a regular source file and cap bytes.
pub fn load(arena: Allocator, io: std.Io, env: *const std.process.Environ.Map, path: Text) !LoadResult {
    if (std.mem.findScalar(u8, path, 0) != null) return .{ .rejected = nul_path_message };
    if (!std.unicode.utf8ValidateSlice(path)) return unsupported(arena, path, "path is not UTF-8");
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    // Check the opened file, not a potentially different file at its path.
    // A FIFO must not wait for a writer before we can reject it.
    const fd = std.c.open(try scratch.allocator().dupeSentinel(u8, path, 0), .{ .ACCMODE = .RDONLY, .NONBLOCK = true, .CLOEXEC = true });
    if (fd < 0) return switch (std.c.errno(fd)) {
        .NOENT => readFailure(arena, path, error.FileNotFound),
        .ACCES, .PERM => readFailure(arena, path, error.AccessDenied),
        else => unsupported(arena, path, "cannot open applet source"),
    };
    const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
    defer file.close(io);
    const stat = file.stat(io) catch |err| return readFailure(arena, path, err);
    if (stat.kind != .file) return unsupported(arena, path, "applet signature requires a regular source file");
    if (stat.size > zxsh.max_source_bytes) return unsupported(arena, path, "source exceeds the native checker budget");
    var buffer: [4096]u8 = undefined;
    var reader = file.reader(io, &buffer);
    const source = reader.interface.allocRemaining(scratch.allocator(), .limited(zxsh.max_source_bytes)) catch |err|
        return readFailure(arena, path, err);
    return fromSource(arena, io, env, path, source);
}

/// Build from the true checked root entry, with the verified native
/// parser metadata as the contract. The normal checker/lowerer run with
/// purpose .check and analysis output, so no prepared execution cache,
/// cli routing, evaluator, default evaluation or external program runs.
/// Discard the full source/program arena once the small binding metadata
/// has been copied into the caller's arena.
pub fn fromSource(arena: Allocator, io: std.Io, env: *const std.process.Environ.Map, path: Text, text: Text) !LoadResult {
    if (!std.unicode.utf8ValidateSlice(path)) return unsupported(arena, path, "path is not UTF-8");
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    const work = scratch.allocator();
    var analysis: zxsh.Analysis = undefined;
    const prepared = zxsh.prepareScriptAnalyzed(work, io, env, path, text, .check, &analysis) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SourceTooLarge => return unsupported(arena, path, "source exceeds the native checker budget"),
        error.VerificationFailed => return unsupported(arena, path, "native CLI metadata did not pass verification"),
    };
    const script = switch (prepared) {
        .project_error => |message| return unsupported(arena, path, message),
        .prepared => |value| switch (value) {
            .rejected => |failure| {
                if (failure.hasUnsupported()) return unsupported(arena, path, "native checking refused the applet source");
                return reject(arena, path, "the applet does not check cleanly");
            },
            .program => |program| program,
        },
    };
    if (script.notes.len != 0) return unsupported(arena, path, "native applet checking produced unqualified diagnostics");
    const no_root = "expected exactly one `cli main` entry without a subcommand path";
    var declared: ?*const zxsh.check.FuncInfo = null;
    for (analysis.facts.funcs) |*func| {
        if (func.module != 0 or !func.decl.cli or func.decl.cli_path.len != 0) continue;
        if (declared != null) return reject(arena, path, no_root);
        declared = func;
    }
    const root = declared orelse return reject(arena, path, no_root);
    const metadata = script.ir.cli orelse return unsupported(arena, path, "checked root CLI has no verified parser metadata");
    var found: ?zxsh.ir.CliEntry = null;
    for (script.ir.cli_entries) |entry| {
        if (entry.path.len != 0) continue;
        if (found != null) return unsupported(arena, path, "verified root CLI metadata is ambiguous");
        found = entry;
    }
    const entry = found orelse return unsupported(arena, path, "checked root CLI has no verified root parser entry");
    const start: usize = entry.params.start;
    const len: usize = entry.params.len;
    if (start > metadata.len or len > metadata.len - start or len != root.params.len or len != root.decl.params.len or len != root.cli_parameters.len)
        return unsupported(arena, path, "checked CLI parameter range does not match verified metadata");
    if (!optionalTextEqual(entry.name, root.cli_name) or !optionalTextEqual(entry.help, root.cli_help))
        return unsupported(arena, path, "checked CLI entry metadata differs from its verified parser");
    const params = metadata[start .. start + len];
    for (params, root.params, root.decl.params, root.cli_parameters) |param, ty, written, checked| {
        if (param.ty != ty or !std.mem.eql(u8, param.name, written.name) or param.rest != written.rest or
            (param.default_text != null) != (written.default != null) or !optionalTextEqual(param.form.text(), checked.form) or
            param.minimum != checked.minimum)
            return unsupported(arena, path, "checked CLI parameter differs from its verified parser");
    }
    const contract = Contract.fromVerified(arena, path, entry.name, entry.help != null, params) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.UnsupportedContract => return unsupported(arena, path, "checked CLI parameter domain is outside the admitted scalar parser contract"),
    };
    return .{ .contract = contract };
}

test "checked CLI metadata retains a computed default's presence without running it" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    defer env.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const text =
        "##! Pure CLI computed default fixture.\n" ++
        "pure unavailable_default() -> Int { 1 / 0 }\n" ++
        "## No effects or executable body.\n" ++
        "cli main(count: Int = unavailable_default()) [] {}\n";
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "applet.xsh", .data = text });
    const cwd = try tmp.dir.realPathFileAlloc(std.testing.io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ cwd, "applet.xsh" });
    const loaded = try load(arena, std.testing.io, &env, path);
    try std.testing.expect(loaded == .contract);
    const contract = loaded.contract;
    try std.testing.expectEqual(@as(usize, 1), contract.params.len);
    try std.testing.expectEqualStrings("", contract.params[0].default_text.?);
    try std.testing.expect((try contract.argumentError(arena, &.{})) == .accepted);
    try std.testing.expect((try contract.argumentError(arena, &.{ "--count", "2" })) == .accepted);
    const rejected = try contract.argumentError(arena, &.{"--count"});
    try std.testing.expectEqualStrings("missing value for --count at argv[0]", rejected.rejected);
}

test "loading ordinary main or malformed checked body never creates an argument contract" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    defer env.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const cwd = try tmp.dir.realPathFileAlloc(std.testing.io, ".", arena);
    const cases = [_]struct { name: Text, source: Text, refusal: Text }{
        .{ .name = "plain.xsh", .source = "proc main() {}\n", .refusal = "expected exactly one `cli main` entry without a subcommand path" },
        .{ .name = "sub.xsh", .source = "cli main sub() [] {}\n", .refusal = "expected exactly one `cli main` entry without a subcommand path" },
        .{ .name = "body.xsh", .source = "cli main(count: Int) -> Int { \"wrong\" }\n", .refusal = "the applet does not check cleanly" },
    };
    for (cases) |case| {
        try tmp.dir.writeFile(std.testing.io, .{ .sub_path = case.name, .data = case.source });
        const path = try std.fs.path.join(arena, &.{ cwd, case.name });
        const result = try load(arena, std.testing.io, &env, path);
        try std.testing.expect(result == .rejected);
        const expected = try std.fmt.allocPrint(arena, "{s}: {s}", .{ path, case.refusal });
        try std.testing.expectEqualStrings(expected, result.rejected);
    }
    const missing = try std.fs.path.join(arena, &.{ cwd, "missing.xsh" });
    const result = try load(arena, std.testing.io, &env, missing);
    try std.testing.expect(result == .rejected);
    try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}: No such file or directory (os error 2)", .{missing}), result.rejected);
}

test "an applet path with an embedded NUL is rejected before opening" {
    var state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    defer env.deinit();
    const result = try load(arena, std.testing.io, &env, "unused\x00path");
    try std.testing.expect(result == .rejected);
    try std.testing.expectEqualStrings(nul_path_message, result.rejected);
}
