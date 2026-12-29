//! CLI for the deterministic profile-comparison subcommand. Do not route
//! execution profiling here; that requires native runtime attribution.
const std = @import("std");
const profile = @import("profile_compare.zig");
const Allocator = std.mem.Allocator;

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

pub fn selected(args: []const []const u8) bool {
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (eql(arg, "--compare")) return true;
        if (!std.mem.startsWith(u8, arg, "-")) return false;
        if (eql(arg, "--json") or eql(arg, "--folded") or eql(arg, "--threshold")) {
            i += 1;
        }
    }
    return false;
}

fn invalid(err: *std.Io.Writer, message: []const u8) !u8 {
    try err.print("xsht: {s}\n", .{message});
    return 2;
}

fn profileError(err: *std.Io.Writer, path: []const u8, message: []const u8) !u8 {
    try err.print("xsht profile: {s}: {s}\n", .{ path, message });
    return 2;
}

fn ioMessage(failure: anyerror) []const u8 {
    return switch (failure) {
        error.FileNotFound => "No such file or directory (os error 2)",
        error.AccessDenied => "Permission denied (os error 13)",
        error.IsDir => "Is a directory (os error 21)",
        error.NotDir => "Not a directory (os error 20)",
        else => @errorName(failure),
    };
}

fn read(arena: Allocator, io: std.Io, err: *std.Io.Writer, path: []const u8) !?profile.Input {
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 * 1024 * 1024)) catch |failure| {
        if (failure == error.OutOfMemory) return error.OutOfMemory;
        _ = try profileError(err, path, ioMessage(failure));
        return null;
    };
    const report = std.json.parseFromSliceLeaky(profile.Input, arena, bytes, .{ .ignore_unknown_fields = true }) catch |failure| {
        if (failure == error.OutOfMemory) return error.OutOfMemory;
        _ = try profileError(err, path, @errorName(failure));
        return null;
    };
    if (!eql(report.format, profile.format)) {
        _ = try profileError(err, path, "unsupported profile format");
        return null;
    }
    return report;
}

pub fn run(arena: Allocator, io: std.Io, out: *std.Io.Writer, err: *std.Io.Writer, args: []const []const u8, help: []const u8) !u8 {
    var positional: [2][]const u8 = undefined;
    var count: usize = 0;
    var comparing = false;
    var quiet = false;
    var folded = false;
    var threshold_arg: []const u8 = "10";
    var json: ?[]const u8 = null;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (!std.mem.startsWith(u8, arg, "-")) {
            if (count < positional.len) positional[count] = arg;
            count += 1;
            continue;
        }
        if (eql(arg, "--help") or eql(arg, "-h")) {
            try out.writeAll(help);
            return 0;
        }
        if (eql(arg, "--compare")) {
            comparing = true;
            continue;
        }
        if (eql(arg, "--quiet")) {
            quiet = true;
            continue;
        }
        const equals = std.mem.indexOfScalar(u8, arg, '=');
        const name = if (equals) |at| arg[0..at] else arg;
        if (!eql(name, "--json") and !eql(name, "--threshold") and !eql(name, "--folded")) {
            try err.print("xsht: unknown `xsht profile` option '{s}'\n", .{arg});
            return 2;
        }
        const value = if (equals) |at| arg[at + 1 ..] else blk: {
            i += 1;
            if (i == args.len) {
                const metavar = if (eql(name, "--folded")) "PATH" else "a value";
                try err.print("xsht: `{s}` requires {s}\n", .{ name, metavar });
                return 2;
            }
            break :blk args[i];
        };
        if (eql(name, "--json")) json = value else if (eql(name, "--threshold")) threshold_arg = value else folded = true;
    }
    if (!comparing) return invalid(err, "`xsht profile --compare` requires BASE.json NEW.json and does not accept --folded");
    if (quiet) return invalid(err, "`--quiet` cannot be combined with `--compare`");
    if (count != 2 or folded) return invalid(err, "`xsht profile --compare` requires BASE.json NEW.json and does not accept --folded");
    // Do not admit Zig-specific separators or hexadecimal float syntax.
    for (threshold_arg) |byte| if (std.mem.indexOfScalar(u8, "0123456789.eE+-", byte) == null)
        return invalid(err, "`--threshold` must be a nonnegative percentage");
    const threshold = std.fmt.parseFloat(f64, threshold_arg) catch return invalid(err, "`--threshold` must be a nonnegative percentage");
    if (!std.math.isFinite(threshold) or threshold < 0) return invalid(err, "`--threshold` must be a nonnegative percentage");
    const base = (try read(arena, io, err, positional[0])) orelse return 2;
    const new = (try read(arena, io, err, positional[1])) orelse return 2;
    const result = profile.compare(arena, base, new, threshold) catch |failure| {
        if (failure == error.OutOfMemory) return error.OutOfMemory;
        try err.print("xsht profile: {s}\n", .{@errorName(failure)});
        return 2;
    };
    if (json) |path| {
        var rendered: std.Io.Writer.Allocating = .init(arena);
        defer rendered.deinit();
        try result.writeJson(&rendered.writer);
        std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = rendered.written() }) catch |failure|
            return profileError(err, path, ioMessage(failure));
    }
    try result.writeText(out);
    return result.outcome.status();
}

test "profile CLI reads reports, writes JSON, and returns a real comparison result" {
    const t = std.testing;
    var state: std.heap.ArenaAllocator = .init(t.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const before =
        "{\"format\":\"xsht-profile/1\",\"execution_status\":0,\"complete\":true," ++
        "\"completeness\":{\"mode\":\"attribution\",\"dropped\":0,\"overhead_ns_per_hook\":1}," ++
        "\"sites\":[{\"kind\":\"pure\",\"name\":\"measured\",\"file\":\"fixture.xsh\"," ++
        "\"definition_span\":{\"start\":1},\"calls\":1,\"inclusive_ns\":100,\"exclusive_ns\":100}]}";
    const after =
        "{\"format\":\"xsht-profile/1\",\"execution_status\":0,\"complete\":true," ++
        "\"completeness\":{\"mode\":\"attribution\",\"dropped\":0,\"overhead_ns_per_hook\":1}," ++
        "\"sites\":[{\"kind\":\"pure\",\"name\":\"measured\",\"file\":\"fixture.xsh\"," ++
        "\"definition_span\":{\"start\":1},\"calls\":1,\"inclusive_ns\":200,\"exclusive_ns\":200}]}";
    try tmp.dir.writeFile(t.io, .{ .sub_path = "base.json", .data = before });
    try tmp.dir.writeFile(t.io, .{ .sub_path = "new.json", .data = after });
    const directory = try tmp.dir.realPathFileAlloc(t.io, ".", arena);
    const base_path = try std.fs.path.join(arena, &.{ directory, "base.json" });
    const new_path = try std.fs.path.join(arena, &.{ directory, "new.json" });
    const output_path = try std.fs.path.join(arena, &.{ directory, "report.json" });
    const arguments = [_][]const u8{ "--compare", base_path, new_path, "--json", output_path };
    try t.expect(selected(&arguments));
    try t.expect(!selected(&.{ "script.xsh", "--compare" }));
    var output: std.Io.Writer.Allocating = .init(t.allocator);
    defer output.deinit();
    var diagnostic: std.Io.Writer.Allocating = .init(t.allocator);
    defer diagnostic.deinit();
    try t.expectEqual(@as(u8, 1), try run(arena, t.io, &output.writer, &diagnostic.writer, &arguments, ""));
    try t.expectEqualStrings(
        "profile comparison: exclusive ns  inclusive ns  calls  site\n" ++
            "+100 +100 +0 measured fixture.xsh matched REGRESSED\n" ++
            "profile comparison: regressed\n",
        output.written(),
    );
    try t.expectEqualStrings("", diagnostic.written());
    const generated = try tmp.dir.readFileAlloc(t.io, "report.json", arena, .limited(16 * 1024));
    try t.expect(std.mem.indexOf(u8, generated, "\"outcome\":\"regressed\"") != null);
    try t.expectEqual(@as(u8, 2), try run(arena, t.io, &output.writer, &diagnostic.writer, &.{
        "--compare", base_path, new_path, "--threshold=-1",
    }, ""));
    try t.expectEqualStrings("xsht: `--threshold` must be a nonnegative percentage\n", diagnostic.written());
}
