const std = @import("std");
const zxsh = @import("zxsh.zig");
const handler_format = @import("handler_format.zig");
const diag = zxsh.diag;
const unsupported_format: Result = .{ .unsupported = "formatting outside the supported guard error-handler layout" };

pub const Command = enum { lint_fix, fmt };

pub const Exit = enum(u8) { ok = 0, rejected = 2, write_failed = 4 };

pub const Result = union(enum) { status: Exit, unsupported: []const u8 };

pub fn migrationOnly(diagnostics: []const diag.Diagnostic) bool {
    if (diagnostics.len == 0) return false;
    for (diagnostics) |finding| {
        if (!std.mem.eql(u8, finding.code, "parse.block-header-migration") and
            !std.mem.eql(u8, finding.code, "parse.compatibility-vocabulary")) return false;
    }
    return true;
}

fn unportedMigrationOnly(diagnostics: []const diag.Diagnostic) bool {
    var unported = false;
    for (diagnostics) |finding| {
        if (std.mem.eql(u8, finding.code, "parse.enum-migration") or
            (std.mem.eql(u8, finding.code, "check.removed-record-require") and finding.help != null))
        {
            unported = true;
        } else if (!std.mem.eql(u8, finding.code, "parse.block-header-migration")) return false;
    }
    return unported;
}

fn unportedVocabularyMigration(source: zxsh.Source, diagnostics: []const diag.Diagnostic) ?[]const u8 {
    var byte_count = false;
    var argv_shorthand = false;
    var argv = false;
    var fs_ls = false;
    const entry = source.files[0];
    for (diagnostics) |finding| {
        if (finding.span.start < entry.start or finding.span.end > entry.end) return null;
        if (std.mem.eql(u8, finding.code, "check.unknown-method") and
            std.mem.eql(u8, finding.message, "unknown method `count_bytes` on Str") and
            std.mem.endsWith(u8, source.slice(finding.span), ".count_bytes()"))
        {
            byte_count = true;
        } else if (std.mem.eql(u8, finding.code, "check.unresolved-name") and
            std.mem.eql(u8, finding.message, "unresolved name `ARGV`"))
        {
            argv = true;
            const left = std.mem.trimEnd(u8, source.text[entry.start..finding.span.start], " \t");
            const right = std.mem.trimStart(u8, source.text[finding.span.end..entry.end], " \t");
            argv_shorthand = argv_shorthand or (std.mem.endsWith(u8, left, "{") and std.mem.startsWith(u8, right, "}"));
        } else if (std.mem.eql(u8, finding.code, "check.unknown-module-api") and
            std.mem.eql(u8, finding.message, "unknown module API `fs.ls`"))
        {
            fs_ls = true;
        } else return null;
    }
    if (argv_shorthand) return "the lint migration of ARGV record shorthand to `ARGV: args` is not supported by zxsh yet";
    if (byte_count) return "the lint migration from Str.count_bytes to Str.byte_len is not supported by zxsh yet";
    if (fs_ls) return "the lint migration from fs.ls to fs.children is not supported by zxsh yet";
    if (argv) return "the lint migration from ARGV to args is not supported by zxsh yet";
    return null;
}

pub fn renderMigrationWarnings(err: *std.Io.Writer, source: zxsh.Source, diagnostics: []const diag.Diagnostic) !void {
    for (diagnostics, 0..) |finding, i| {
        if (i != 0) try err.writeByte('\n');
        var warning = finding;
        warning.code = if (std.mem.eql(u8, finding.code, "parse.compatibility-vocabulary")) "lint.compatibility-vocabulary" else "lint.block-header";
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
    if (command == .fmt) {
        if (!std.unicode.utf8ValidateSlice(original)) return unsupported_format;
        const source = try zxsh.Source.init(arena, path, original);
        const edits = try zxsh.parser.handlerHeaderEdits(arena, source);
        if (edits.len == 0) return unsupported_format;
        const formatted = (try applyEdits(arena, original, edits)) orelse return unsupported_format;
        const formatted_source = try zxsh.Source.init(arena, path, formatted);
        if (!try handler_format.isCanonical(arena, formatted_source)) return unsupported_format;
        if (!try usesDefaultFormat(arena, io, cwd, path)) return unsupported_format;
        const checked = try zxsh.prepareScript(arena, io, env, path, formatted, .check);
        if (checked != .prepared or checked.prepared != .program) return unsupported_format;
        return install(arena, io, cwd, err, path, original, formatted);
    }
    const prepared = (try prepare(arena, io, env, err, path, original)) orelse return .{ .status = .rejected };
    const edits = switch (prepared) {
        .rejected => |r| legacy: {
            if (unportedMigrationOnly(r.diagnostics)) return .{ .unsupported = "lint fixes for removed `type` enum declarations and `record.require` calls are not supported by zxsh yet" };
            if (!migrationOnly(r.diagnostics)) {
                if (unportedVocabularyMigration(r.source, r.diagnostics)) |message| return .{ .unsupported = message };
                var checker_edits: std.ArrayList(diag.SourceEdit) = .empty;
                for (r.diagnostics) |finding| {
                    const edit = finding.fix_edit orelse break;
                    if (edit.span.end > r.source.files[0].end) break;
                    try checker_edits.append(arena, edit);
                } else if (checker_edits.items.len != 0) {
                    const changed = (try applyEdits(arena, original, checker_edits.items)) orelse
                        return .{ .unsupported = "overlapping checker fixes are not supported by zxsh yet" };
                    const discovery = @import("xsht_discovery.zig").Discovery;
                    var config = try discovery.init(arena, io, err);
                    const width = try config.lineWidth(path);
                    const patched = try zxsh.Source.init(arena, path, changed);
                    const formatted = (try @import("xsht_format.zig").format(arena, patched, width)) orelse return unsupported_format;
                    const checked = (try prepare(arena, io, env, err, path, formatted)) orelse return .{ .status = .rejected };
                    if (checked == .rejected) return unsupported_format;
                    return install(arena, io, cwd, err, path, original, formatted);
                }
                for (r.diagnostics) |finding| {
                    if (std.mem.eql(u8, finding.code, "check.unsupported-api") and
                        (std.mem.startsWith(u8, finding.message, "`fs.root_mkdir`") or std.mem.startsWith(u8, finding.message, "`fs.root_write`")))
                    {
                        return .{ .unsupported = "lint fixes for removed FsRoot module calls are not supported by zxsh yet" };
                    }
                    const help = finding.help orelse continue;
                    if (std.mem.indexOf(u8, help, " -> ") != null) return .{ .unsupported = "lint fixes beyond guard error-handler headers are not supported by zxsh yet" };
                }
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
        .program => |p| {
            const modern_edits = try zxsh.parser.handlerHeaderEdits(arena, p.source);
            if (modern_edits.len == 0) return .{ .unsupported = "lint fixes beyond guard error-handler headers are not supported by zxsh yet" };
            return .{ .status = .ok };
        },
    };
    const rewritten = (try applyEdits(arena, original, edits)) orelse {
        return .{ .unsupported = "overlapping block-header edits are not supported by zxsh yet" };
    };
    if (std.mem.eql(u8, original, rewritten)) return .{ .status = .ok };
    const checked = (try prepare(arena, io, env, err, path, rewritten)) orelse return .{ .status = .rejected };
    if (checked == .rejected) {
        if (unportedVocabularyMigration(checked.rejected.source, checked.rejected.diagnostics)) |message| return .{ .unsupported = message };
        try diag.renderAll(err, checked.rejected.source, checked.rejected.diagnostics);
        return .{ .status = .rejected };
    }
    return install(arena, io, cwd, err, path, original, rewritten);
}

fn usesDefaultFormat(arena: std.mem.Allocator, io: std.Io, cwd: std.Io.Dir, path: []const u8) error{OutOfMemory}!bool {
    const absolute = cwd.realPathFileAlloc(io, path, arena) catch |cause| switch (cause) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false,
    };
    const working_directory = std.process.currentPathAlloc(io, arena) catch |cause| switch (cause) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return false,
    };
    const written = try std.fs.path.resolve(arena, &.{ working_directory, path });
    for ([_][]const u8{ written, absolute }) |candidate| {
        var current = std.fs.path.dirname(candidate);
        while (current) |directory| {
            const config = try std.fs.path.join(arena, &.{ directory, "xsht-config.ini" });
            if (cwd.statFile(io, config, .{})) |_| {
                return false;
            } else |cause| {
                if (cause != error.FileNotFound) return false;
            }
            current = std.fs.path.dirname(directory);
        }
    }
    return true;
}

pub fn install(arena: std.mem.Allocator, io: std.Io, cwd: std.Io.Dir, err: *std.Io.Writer, path: []const u8, original: []const u8, rewritten: []const u8) !Result {
    if (std.mem.eql(u8, original, rewritten)) return .{ .status = .ok };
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

pub fn applyEdits(arena: std.mem.Allocator, original: []const u8, edits: []diag.SourceEdit) !?[]const u8 {
    std.mem.sort(diag.SourceEdit, edits, {}, struct {
        fn lessThan(_: void, a: diag.SourceEdit, b: diag.SourceEdit) bool {
            return a.span.start < b.span.start or (a.span.start == b.span.start and a.span.end < b.span.end);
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

test "lint fixes refuse only rejections made of migrations zxsh cannot apply" {
    const span: @FieldType(diag.Diagnostic, "span") = .{ .start = 0, .end = 1 };
    const enum_migration: diag.Diagnostic = .{ .code = "parse.enum-migration", .message = "", .span = span, .label = "" };
    const fixable_require: diag.Diagnostic = .{ .code = "check.removed-record-require", .message = "", .span = span, .label = "", .help = "{name: 7}.require(Name)" };
    const unfixable_require: diag.Diagnostic = .{ .code = "check.removed-record-require", .message = "", .span = span, .label = "" };
    const header: diag.Diagnostic = .{ .code = "parse.block-header-migration", .message = "", .span = span, .label = "" };
    const mismatch: diag.Diagnostic = .{ .code = "check.type-mismatch", .message = "", .span = span, .label = "" };
    try std.testing.expect(unportedMigrationOnly(&.{enum_migration}));
    try std.testing.expect(unportedMigrationOnly(&.{ fixable_require, header }));
    try std.testing.expect(!unportedMigrationOnly(&.{unfixable_require}));
    try std.testing.expect(!unportedMigrationOnly(&.{ enum_migration, mismatch }));
    try std.testing.expect(!unportedMigrationOnly(&.{header}));
}
