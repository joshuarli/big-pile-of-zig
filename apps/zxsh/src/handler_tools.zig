const std = @import("std");
const zxsh = @import("zxsh.zig");
const diag = zxsh.diag;

pub const Command = enum { lint_fix, fmt };

pub const Exit = enum(u8) { ok = 0, rejected = 2, write_failed = 4 };

pub const Result = union(enum) { status: Exit, unsupported: []const u8 };

pub fn migrationOnly(diagnostics: []const diag.Diagnostic) bool {
    if (diagnostics.len == 0) return false;
    for (diagnostics) |finding| {
        if (!std.mem.eql(u8, finding.code, "parse.block-header-migration")) return false;
    }
    return true;
}

pub fn renderMigrationWarnings(err: *std.Io.Writer, source: zxsh.Source, diagnostics: []const diag.Diagnostic) !void {
    for (diagnostics, 0..) |finding, i| {
        if (i != 0) try err.writeByte('\n');
        var warning = finding;
        warning.code = "lint.block-header";
        warning.severity = .warn;
        warning.primary_marker = '^';
        try diag.render(err, source, warning);
    }
}

pub fn run(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, command: Command, path: []const u8) !Result {
    const cwd = std.Io.Dir.cwd();
    const stat = cwd.statFile(io, path, .{}) catch |cause| {
        try err.print("xsht: failed to read '{s}': {s}\n", .{ path, @errorName(cause) });
        return .{ .status = .rejected };
    };
    if (stat.kind != .file) return .{ .unsupported = "only explicit files are supported for block-header edits" };
    const original = cwd.readFileAlloc(io, path, arena, .limited(zxsh.max_source_bytes)) catch |cause| {
        try err.print("xsht: failed to read '{s}': {s}\n", .{ path, @errorName(cause) });
        return .{ .status = .rejected };
    };
    const prepared = (try prepare(arena, io, env, err, path, original)) orelse return .{ .status = .rejected };
    const edits = switch (prepared) {
        .rejected => |r| legacy: {
            if (command != .lint_fix or !migrationOnly(r.diagnostics)) {
                try diag.renderAll(err, r.source, r.diagnostics);
                return .{ .status = .rejected };
            }
            var legacy_edits: std.ArrayList(diag.SourceEdit) = .empty;
            for (r.diagnostics) |finding| {
                const edit = finding.migration_edit orelse {
                    try renderMigrationWarnings(err, r.source, r.diagnostics);
                    return .{ .status = .rejected };
                };
                if (edit.span.end > r.source.files[0].end) {
                    return .{ .unsupported = "lint fixes in imported files are not supported by zxsh yet" };
                }
                try legacy_edits.append(arena, edit);
            }
            break :legacy legacy_edits.items;
        },
        .program => |p| modern: {
            const modern_edits = try zxsh.parser.handlerHeaderEdits(arena, p.source);
            if (modern_edits.len == 0) return .{ .unsupported = switch (command) {
                .fmt => "formatting beyond guard error-handler headers is not supported by zxsh yet",
                .lint_fix => "lint fixes beyond guard error-handler headers are not supported by zxsh yet",
            } };
            if (command == .lint_fix) return .{ .status = .ok };
            break :modern modern_edits;
        },
    };
    const rewritten = (try applyEdits(arena, original, edits)) orelse {
        return .{ .unsupported = "overlapping block-header edits are not supported by zxsh yet" };
    };
    if (std.mem.eql(u8, original, rewritten)) return .{ .status = .ok };
    const checked = (try prepare(arena, io, env, err, path, rewritten)) orelse return .{ .status = .rejected };
    if (checked == .rejected) {
        try diag.renderAll(err, checked.rejected.source, checked.rejected.diagnostics);
        return .{ .status = .rejected };
    }
    replaceFile(arena, io, cwd, path, original, rewritten) catch |cause| {
        try err.print("xsht: failed to write '{s}': {s}\n", .{ path, @errorName(cause) });
        return .{ .status = .write_failed };
    };
    return .{ .status = .ok };
}

fn prepare(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, path: []const u8, text: []const u8) !?zxsh.Prepared {
    return switch (try zxsh.prepareScript(arena, io, env, path, text, .check)) {
        .prepared => |prepared| prepared,
        .project_error => |message| {
            try err.print("xsht: {s}\n", .{message});
            return null;
        },
    };
}

fn applyEdits(arena: std.mem.Allocator, original: []const u8, edits: []diag.SourceEdit) !?[]const u8 {
    std.mem.sort(diag.SourceEdit, edits, {}, struct {
        fn lessThan(_: void, a: diag.SourceEdit, b: diag.SourceEdit) bool {
            return a.span.start < b.span.start;
        }
    }.lessThan);
    var rewritten: std.ArrayList(u8) = .empty;
    var end: u32 = 0;
    for (edits) |edit| {
        if (edit.span.start < end or edit.span.end > original.len) return null;
        try rewritten.appendSlice(arena, original[end..edit.span.start]);
        try rewritten.appendSlice(arena, edit.replacement);
        end = edit.span.end;
    }
    try rewritten.appendSlice(arena, original[end..]);
    return rewritten.items;
}

fn replaceFile(arena: std.mem.Allocator, io: std.Io, cwd: std.Io.Dir, path: []const u8, original: []const u8, rewritten: []const u8) !void {
    const source = try cwd.openFile(io, path, .{ .mode = .read_write });
    defer source.close(io);
    const stat = try source.stat(io);
    var path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const path_len = try source.realPath(io, &path_buffer);
    const resolved = path_buffer[0..path_len];
    var file = try cwd.createFileAtomic(io, resolved, .{ .replace = true, .permissions = stat.permissions });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, rewritten);
    try file.file.setPermissions(io, stat.permissions);
    const current = try cwd.readFileAlloc(io, resolved, arena, .limited(zxsh.max_source_bytes));
    if (!std.mem.eql(u8, original, current)) return error.SourceChanged;
    try file.replace(io);
}
