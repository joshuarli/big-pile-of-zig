const std = @import("std");
const zxsh = @import("zxsh.zig");
const handler_format = @import("handler_format.zig");
const xsht_format = @import("xsht_format.zig");
const xsht_lint = @import("xsht_lint.zig");
const Discovery = @import("xsht_discovery.zig").Discovery;
const diag = zxsh.diag;
const unsupported_format: Result = .{ .unsupported = "formatting outside the supported guard error-handler layout" };

pub const Command = enum { lint_fix, lint_fix_import, fmt };

pub const Exit = enum(u8) { ok = 0, findings = 1, rejected = 2, write_failed = 4 };

pub const Result = union(enum) { status: Exit, unsupported: []const u8 };

pub fn migrationOnly(diagnostics: []const diag.Diagnostic) bool {
    if (diagnostics.len == 0) return false;
    for (diagnostics) |finding| {
        if (!std.mem.eql(u8, finding.code, "parse.block-header-migration") and
            !std.mem.eql(u8, finding.code, "parse.compatibility-vocabulary") and
            !std.mem.eql(u8, finding.code, "parse.env-scope-migration") and
            (!std.mem.eql(u8, finding.code, "check.compatibility-vocabulary") or finding.migration_edit == null)) return false;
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

pub fn renderMigrationWarnings(err: *std.Io.Writer, source: zxsh.Source, diagnostics: []const diag.Diagnostic) !void {
    for (diagnostics, 0..) |finding, i| {
        if (i != 0) try err.writeByte('\n');
        var warning = finding;
        warning.code = if (std.mem.eql(u8, finding.code, "parse.block-header-migration"))
            "lint.block-header"
        else if (std.mem.eql(u8, finding.code, "parse.env-scope-migration"))
            "lint.env-scope"
        else
            "lint.compatibility-vocabulary";
        warning.severity = .warn;
        warning.primary_marker = '^';
        try diag.render(err, source, warning);
    }
}

pub fn run(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, command: Command, path: []const u8) !Result {
    var printed: std.StringHashMapUnmanaged(void) = .empty;
    return runWithDiagnostics(arena, io, env, err, command, path, &printed);
}

pub fn runWithDiagnostics(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, command: Command, path: []const u8, printed: *std.StringHashMapUnmanaged(void)) !Result {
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
    var analysis: zxsh.Analysis = undefined;
    const prepared = (try prepareAnalyzed(arena, io, env, err, path, original, &analysis)) orelse return .{ .status = .rejected };
    var discovery = try Discovery.init(arena, io, err);
    const source = switch (prepared) {
        .program => |p| p.source,
        .rejected => |r| r.source,
    };
    discovery.validateLintConfigs(source) catch |failure| switch (failure) {
        error.DiscoveryFailed => return .{ .status = .rejected },
        else => return failure,
    };
    const edits = switch (prepared) {
        .rejected => |r| legacy: {
            if (unportedMigrationOnly(r.diagnostics)) return .{ .unsupported = "lint fixes for removed `type` enum declarations and `record.require` calls are not supported by zxsh yet" };
            if (!migrationOnly(r.diagnostics)) {
                if (r.analysis) |*rejected_analysis| {
                    const warning_only = for (r.diagnostics) |finding| {
                        if (finding.severity == .err) break false;
                    } else true;
                    if (warning_only) {
                        return lintChecked(arena, io, env, err, path, original, r.source, rejected_analysis, &discovery, command, printed, &.{});
                    }
                }
                var checker_edits: std.ArrayList(diag.SourceEdit) = .empty;
                for (r.diagnostics) |finding| {
                    if (!finding.hasFix()) break;
                    if (!try appendFixEdits(arena, &checker_edits, finding, r.source.files[0].end)) break;
                } else if (checker_edits.items.len != 0) {
                    const changed = (try applyEdits(arena, original, checker_edits.items)) orelse
                        return .{ .unsupported = "overlapping checker fixes are not supported by zxsh yet" };
                    const width = try discovery.lineWidth(path);
                    const patched = try zxsh.Source.init(arena, path, changed);
                    const formatted = (try xsht_format.format(arena, patched, width)) orelse return unsupported_format;
                    var after: zxsh.Analysis = undefined;
                    const checked = (try prepareAnalyzed(arena, io, env, err, path, formatted, &after)) orelse return .{ .status = .rejected };
                    if (checked == .rejected) return unsupported_format;
                    return lintChecked(arena, io, env, err, path, original, checked.program.source, &after, &discovery, command, printed, &.{});
                }
                if (r.analysis) |*rejected_analysis| {
                    var only_check_diagnostics = true;
                    for (r.diagnostics) |finding| {
                        if (!std.mem.startsWith(u8, finding.code, "check.")) {
                            only_check_diagnostics = false;
                            break;
                        }
                    }
                    if (only_check_diagnostics) return lintChecked(arena, io, env, err, path, original, r.source, rejected_analysis, &discovery, command, printed, r.diagnostics);
                }
                for (r.diagnostics) |finding| {
                    if (std.mem.eql(u8, finding.code, "check.unsupported-api") and
                        (std.mem.startsWith(u8, finding.message, "`fs.root_mkdir`") or std.mem.startsWith(u8, finding.message, "`fs.root_write`")))
                    {
                        return .{ .unsupported = "lint fixes for removed FsRoot module calls are not supported by zxsh yet" };
                    }
                    const help = finding.help orelse continue;
                    if (std.mem.eql(u8, finding.code, "check.compatibility-vocabulary") and std.mem.indexOf(u8, help, " -> ") != null and finding.migration_edit == null)
                        return .{ .unsupported = "lint fixes beyond guard error-handler headers are not supported by zxsh yet" };
                }
                try renderNew(arena, err, r.source, r.diagnostics, printed);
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
        .program => |p| return lintChecked(arena, io, env, err, path, original, p.source, &analysis, &discovery, command, printed, &.{}),
    };
    var rewritten = (try applyEdits(arena, original, edits)) orelse {
        return .{ .unsupported = "overlapping block-header edits are not supported by zxsh yet" };
    };
    if (std.mem.eql(u8, original, rewritten)) return .{ .status = .ok };
    var checked = (try prepare(arena, io, env, err, path, rewritten)) orelse return .{ .status = .rejected };
    if (checked == .rejected and migrationOnly(checked.rejected.diagnostics)) stage: {
        const r = checked.rejected;
        var later: std.ArrayList(diag.SourceEdit) = .empty;
        for (r.diagnostics) |finding| {
            if (!std.mem.eql(u8, finding.code, "check.compatibility-vocabulary")) break :stage;
            const edit = finding.migration_edit orelse break :stage;
            if (edit.span.end > r.source.files[0].end) break :stage;
            try later.append(arena, edit);
        }
        rewritten = (try applyEdits(arena, rewritten, later.items)) orelse break :stage;
        checked = (try prepare(arena, io, env, err, path, rewritten)) orelse return .{ .status = .rejected };
    }
    if (checked == .rejected) {
        try renderNew(arena, err, checked.rejected.source, checked.rejected.diagnostics, printed);
        return .{ .status = .rejected };
    }
    return install(arena, io, cwd, err, path, original, rewritten);
}

fn renderNew(arena: std.mem.Allocator, err: *std.Io.Writer, source: zxsh.Source, diagnostics: []const diag.Diagnostic, printed: *std.StringHashMapUnmanaged(void)) !void {
    var first = true;
    for (diagnostics) |finding| {
        var rendered: std.Io.Writer.Allocating = .init(arena);
        try diag.render(&rendered.writer, source, finding);
        if ((try printed.getOrPut(arena, rendered.written())).found_existing) continue;
        if (!first) try err.writeByte('\n');
        first = false;
        try err.writeAll(rendered.written());
    }
}

fn lintChecked(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, path: []const u8, original: []const u8, source: zxsh.Source, analysis: *const zxsh.Analysis, discovery: *Discovery, command: Command, printed: *std.StringHashMapUnmanaged(void), rejected_diagnostics: []const diag.Diagnostic) !Result {
    const infer_returns = discovery.inferPureReturns(path) catch |failure| switch (failure) {
        error.DiscoveryFailed => return .{ .status = .rejected },
        else => return failure,
    };
    var keyed = discovery.keyedRules(path, &.{}) catch |failure| switch (failure) {
        error.DiscoveryFailed => return .{ .status = .rejected },
        else => return failure,
    };
    keyed.imported = command == .lint_fix_import;
    const width = discovery.lineWidth(path) catch |failure| switch (failure) {
        error.DiscoveryFailed => return .{ .status = .rejected },
        else => return failure,
    };
    var candidate = source.text[0..source.files[0].end];
    var current_source = source;
    var current_analysis = analysis;
    var first_round = true;
    var changed = false;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    try seen.put(arena, candidate, {});
    for (0..64) |_| {
        const findings = try discovery.filterLintFindings(current_source, try std.mem.concat(arena, zxsh.diag.Diagnostic, &.{
            try xsht_lint.Findings.collectGatedState(arena, current_source, current_analysis, infer_returns, keyed, first_round and rejected_diagnostics.len != 0),
            try xsht_lint.Findings.collectReachability(arena, current_source, current_analysis),
        }));
        var edits: std.ArrayList(diag.SourceEdit) = .empty;
        var converted = false;
        for (findings) |finding| {
            if (!try appendFixEdits(arena, &edits, finding, @intCast(candidate.len))) continue;
            if (std.mem.eql(u8, finding.code, "lint.prefer-as-conversion")) converted = true;
        }
        if (edits.items.len == 0) {
            if (first_round and rejected_diagnostics.len != 0) {
                try renderNew(arena, err, current_source, rejected_diagnostics, printed);
                return .{ .status = .rejected };
            }
            if (!changed) {
                for (findings) |finding| if (!finding.hasFix()) try renderNew(arena, err, current_source, &.{finding}, printed);
                for (findings) |finding| if (!finding.hasFix() and xsht_lint.blocksLint(finding)) return .{ .status = .findings };
            }
            return install(arena, io, .cwd(), err, path, original, candidate);
        }
        const rewritten = (try applyEdits(arena, candidate, edits.items)) orelse return .{ .status = .rejected };
        const cleaned = if (converted)
            (try cleanupConversionFixes(arena, io, env, err, path, rewritten)) orelse return .{ .status = .rejected }
        else
            rewritten;
        const rewritten_source = try zxsh.Source.init(arena, path, cleaned);
        const formatted = (try xsht_format.format(arena, rewritten_source, width)) orelse cleaned;
        const next_analysis = try arena.create(zxsh.Analysis);
        const checked = (try prepareAnalyzed(arena, io, env, err, path, formatted, next_analysis)) orelse return .{ .status = .rejected };
        if (checked == .rejected) {
            try renderNew(arena, err, checked.rejected.source, checked.rejected.diagnostics, printed);
            return .{ .status = .rejected };
        }
        candidate = formatted;
        changed = true;
        if ((try seen.getOrPut(arena, candidate)).found_existing) {
            try err.print("xsht: safe fixes for {s} do not converge\n", .{path});
            return .{ .status = .rejected };
        }
        current_source = checked.program.source;
        current_analysis = next_analysis;
        first_round = false;
    }
    try err.print("xsht: safe fixes for {s} exceeded the convergence limit\n", .{path});
    return .{ .status = .rejected };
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
    return prepareAnalyzed(arena, io, env, err, path, text, null);
}

fn prepareAnalyzed(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, path: []const u8, text: []const u8, analysis: ?*zxsh.Analysis) !?zxsh.Prepared {
    return switch (try zxsh.prepareScriptAnalyzed(arena, io, env, path, text, .lint, analysis)) {
        .prepared => |prepared| prepared,
        .project_error => |message| {
            try err.print("xsht: {s}\n", .{message});
            return null;
        },
    };
}

pub fn removeParens(arena: std.mem.Allocator, edits: *std.ArrayList(zxsh.diag.SourceEdit), span: @import("source.zig").Span) !void {
    try edits.appendSlice(arena, &.{
        .{ .span = .{ .start = span.start, .end = span.start + 1 }, .replacement = "" },
        .{ .span = .{ .start = span.end - 1, .end = span.end }, .replacement = "" },
    });
}

pub fn cleanupConversionFixes(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, path: []const u8, text: []const u8) !?[]const u8 {
    var candidate = text;
    while (true) {
        const preparation = try zxsh.prepareScript(arena, io, env, path, candidate, .lint);
        switch (preparation) {
            .project_error => |message| {
                try err.print("xsht: {s}\n", .{message});
                return null;
            },
            .prepared => |prepared| switch (prepared) {
                .program => return candidate,
                .rejected => |rejected| {
                    var removals: std.ArrayList(zxsh.diag.SourceEdit) = .empty;
                    for (rejected.diagnostics) |diagnostic| {
                        if (!std.mem.eql(u8, diagnostic.code, "check.redundant-parens") or diagnostic.span.end > candidate.len) {
                            try zxsh.diag.renderAll(err, rejected.source, rejected.diagnostics);
                            return null;
                        }
                        try removeParens(arena, &removals, diagnostic.span);
                    }
                    if (removals.items.len == 0) return null;
                    candidate = (try applyEdits(arena, candidate, removals.items)) orelse return null;
                },
            },
        }
    }
}

pub fn appendFixEdits(arena: std.mem.Allocator, edits: *std.ArrayList(diag.SourceEdit), finding: diag.Diagnostic, limit: u32) !bool {
    if (!finding.hasFix()) return false;
    var pending: std.ArrayList(diag.SourceEdit) = .empty;
    if (finding.fix_edit) |edit| try pending.append(arena, edit);
    try pending.appendSlice(arena, finding.fix_edits);
    for (pending.items, 0..) |edit, index| {
        if (edit.span.start > edit.span.end or edit.span.end > limit) return false;
        for (pending.items[0..index]) |prior| {
            if (edit.span.start < prior.span.end and prior.span.start < edit.span.end) return false;
        }
        for (edits.items) |other| {
            if (edit.span.start < other.span.end and other.span.start < edit.span.end) return false;
        }
    }
    try edits.appendSlice(arena, pending.items);
    return true;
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

test "checked lint preserves a declined pattern test after fixing another finding" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const script = try std.fs.path.join(arena, &.{ path, "test.xsh" });
    const original =
        \\const count: Int = 1
        \\let result = Ok(7)
        \\let selected = match result {
        \\  # Keep this rationale with the success arm.
        \\  Ok(_) => true,
        \\  else => false
        \\}
        \\print $count
        \\
    ;
    const expected =
        \\const count = 1
        \\let result = Ok(7)
        \\let selected = match result {
        \\  # Keep this rationale with the success arm.
        \\  Ok(_) => true,
        \\  else => false,
        \\}
        \\print $count
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "test.xsh", .data = original });
    var env: std.process.Environ.Map = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const first = try run(arena, testing.io, &env, &err.writer, .lint_fix, script);
    try testing.expectEqual(Exit.ok, first.status);
    try testing.expectEqualStrings(expected, try tmp.dir.readFileAlloc(testing.io, "test.xsh", arena, .limited(4096)));
    const second = try run(arena, testing.io, &env, &err.writer, .lint_fix, script);
    try testing.expectEqual(Exit.findings, second.status);
    try testing.expect(std.mem.indexOf(u8, err.written(), "lint.boolean-pattern-test") != null);
    try testing.expectEqualStrings(expected, try tmp.dir.readFileAlloc(testing.io, "test.xsh", arena, .limited(4096)));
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
