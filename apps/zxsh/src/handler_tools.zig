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

const FixInput = struct {
    loaded: zxsh.loader.Loaded,
    prepared: zxsh.Prepared,
};

pub fn prepareForFix(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, path: []const u8, text: []const u8, analysis: ?*zxsh.Analysis) !?FixInput {
    const cwd = std.process.currentPathAlloc(io, arena) catch ".";
    switch (try zxsh.loader.load(arena, io, cwd, path, text, env.get("XSH_MODULE_PATH"))) {
        .project_error => |message| {
            try err.print("xsht: {s}\n", .{message});
            return null;
        },
        .loaded => |loaded| return .{ .loaded = loaded, .prepared = try zxsh.prepareLoadedAnalyzed(arena, loaded, .lint, analysis) },
    }
}

fn migrationRule(code: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, code, "parse.enum-migration")) return "lint.enum-declaration";
    if (std.mem.eql(u8, code, "check.removed-record-require")) return "lint.removed-record-require";
    if (std.mem.eql(u8, code, "parse.block-header-migration")) return "lint.block-header";
    if (std.mem.eql(u8, code, "parse.env-scope-migration")) return "lint.env-scope";
    if (std.mem.eql(u8, code, "parse.compatibility-vocabulary") or std.mem.eql(u8, code, "check.compatibility-vocabulary")) return "lint.compatibility-vocabulary";
    return null;
}

fn selected(only: []const []const u8, rule: []const u8) bool {
    for (only) |name| if (std.mem.eql(u8, rule, name)) return true;
    return only.len == 0;
}

fn membershipEdits(arena: std.mem.Allocator, graph: zxsh.loader.Loaded, rejected: @FieldType(zxsh.Prepared, "rejected"), edits: *std.ArrayList(diag.SourceEdit)) !void {
    const analysis = rejected.analysis orelse return;
    const bundle = try xsht_lint.Findings.Bundle.init(arena, graph.source, &analysis);
    for (graph.source.files, 0..) |range, i| {
        for (rejected.diagnostics) |finding| {
            if (finding.span.start >= range.start and finding.span.start < range.end) break;
        } else continue;
        const findings = try bundle.collectFile(i, false, .{ .imported = i != 0 }, true);
        for (findings) |finding| {
            if (!std.mem.eql(u8, finding.code, "lint.prefer-in")) continue;
            _ = try appendFixEdits(arena, edits, finding, range.end);
        }
    }
}

fn rewriteModules(arena: std.mem.Allocator, graph: zxsh.loader.Loaded, edits: []diag.SourceEdit) !?zxsh.loader.Loaded {
    const texts = try arena.alloc([]const u8, graph.files.len);
    sortEdits(edits);
    var next: usize = 0;
    for (graph.files, graph.source.files, texts) |file, range, *text| {
        const first = next;
        while (next < edits.len and edits[next].span.start <= range.end) : (next += 1) {
            const span = &edits[next].span;
            if (span.start == range.end and span.end > range.end) break;
            if (file.embedded_template or span.start < range.start or span.end > range.end or span.end < span.start) return null;
            span.start -= range.start;
            span.end -= range.start;
        }
        text.* = if (first == next) file.text else (try applySortedEdits(arena, file.text, edits[first..next])) orelse return null;
    }
    if (next != edits.len) return null;
    return zxsh.loader.reparse(arena, graph, texts);
}

pub fn migrate(arena: std.mem.Allocator, io: std.Io, err: *std.Io.Writer, input: FixInput, only: []const []const u8) !?Result {
    if (input.prepared != .rejected) return null;
    var graph = input.loaded;
    var checked = input.prepared;
    var requested = false;
    var membership = selected(only, "lint.prefer-in");
    var imported = false;
    var record = false;
    for (checked.rejected.diagnostics) |finding| {
        if (finding.span.start > graph.source.files[0].end) imported = true;
        if (!std.mem.eql(u8, finding.code, "check.removed-membership")) membership = false;
        const rule = migrationRule(finding.code) orelse continue;
        if (std.mem.eql(u8, finding.code, "check.removed-record-require")) record = true;
        if (selected(only, rule) or (std.mem.eql(u8, finding.code, "parse.enum-migration") and selected(only, "lint.removed-record-require"))) requested = true;
    }
    if (!requested and !(membership and imported)) return null;
    for (0..2) |stage| {
        const diagnostics = checked.rejected.diagnostics;
        var edits: std.ArrayList(diag.SourceEdit) = .empty;
        if (membership) {
            try membershipEdits(arena, graph, checked.rejected, &edits);
        } else for (diagnostics) |finding| {
            if (std.mem.eql(u8, finding.code, "parse.module-load")) continue;
            if (stage == 0 and record and std.mem.eql(u8, finding.code, "check.field-access")) continue;
            if (migrationRule(finding.code) == null or (stage != 0 and !std.mem.startsWith(u8, finding.code, "check."))) {
                try diag.renderAll(err, graph.source, diagnostics);
                return .{ .status = .rejected };
            }
            if (finding.migration_edit) |edit| {
                try edits.append(arena, edit);
            } else if (finding.fix_edits.len != 0) {
                try edits.appendSlice(arena, finding.fix_edits);
            } else {
                try renderMigrationWarnings(err, graph.source, diagnostics);
                return .{ .status = .findings };
            }
        }
        if (edits.items.len == 0) break;
        graph = (try rewriteModules(arena, graph, edits.items)) orelse
            return .{ .unsupported = "migration edits overlap or change module imports" };
        checked = try zxsh.prepareLoaded(arena, graph, .lint);
        if (checked == .program) {
            for (input.loaded.files, graph.files) |before, after| {
                if (std.mem.eql(u8, before.text, after.text)) continue;
                const result = try install(arena, io, .cwd(), err, before.absolute, before.text, after.text);
                if (result != .status or result.status != .ok) return result;
            }
            return .{ .status = .ok };
        }
        if (membership) break;
    }
    try diag.renderAll(err, graph.source, checked.rejected.diagnostics);
    return .{ .status = .rejected };
}

pub fn renderMigrationWarnings(err: *std.Io.Writer, source: zxsh.Source, diagnostics: []const diag.Diagnostic) !void {
    var rendered = false;
    for (diagnostics) |finding| {
        var warning = finding;
        warning.code = migrationRule(finding.code) orelse continue;
        if (rendered) try err.writeByte('\n');
        rendered = true;
        warning.severity = .warn;
        warning.primary_marker = '^';
        try diag.render(err, source, warning);
    }
}

pub const LintReport = struct {
    printed: std.StringHashMapUnmanaged(void) = .empty,
    findings: usize = 0,
    notes: usize = 0,
};

pub fn run(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, command: Command, path: []const u8) !Result {
    var report: LintReport = .{};
    return runWithDiagnostics(arena, io, env, err, command, path, &report);
}

pub fn runWithDiagnostics(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, command: Command, path: []const u8, report: *LintReport) !Result {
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
    const input = (try prepareForFix(arena, io, env, err, path, original, &analysis)) orelse return .{ .status = .rejected };
    const prepared = input.prepared;
    var discovery = try Discovery.init(arena, io, err);
    const source = switch (prepared) {
        .program => |p| p.source,
        .rejected => |r| r.source,
    };
    discovery.validateLintConfigs(source) catch |failure| switch (failure) {
        error.DiscoveryFailed => return .{ .status = .rejected },
        else => return failure,
    };
    if (try migrate(arena, io, err, input, &.{})) |result| return result;
    switch (prepared) {
        .rejected => |r| {
            if (r.analysis) |*rejected_analysis| {
                const warning_only = for (r.diagnostics) |finding| {
                    if (finding.severity == .err) break false;
                } else true;
                if (warning_only) {
                    return lintChecked(arena, io, env, err, path, original, r.source, rejected_analysis, &discovery, command, report, &.{}, &.{});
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
                return lintChecked(arena, io, env, err, path, original, checked.program.source, &after, &discovery, command, report, &.{}, &.{});
            }
            if (r.analysis) |*rejected_analysis| {
                var only_check_diagnostics = true;
                for (r.diagnostics) |finding| {
                    if (!std.mem.startsWith(u8, finding.code, "check.")) {
                        only_check_diagnostics = false;
                        break;
                    }
                }
                if (only_check_diagnostics) return lintChecked(arena, io, env, err, path, original, r.source, rejected_analysis, &discovery, command, report, r.diagnostics, &.{});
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
            try renderNew(arena, err, r.source, r.diagnostics, report);
            return .{ .status = .rejected };
        },
        .program => |p| return lintChecked(arena, io, env, err, path, original, p.source, &analysis, &discovery, command, report, &.{}, p.notes),
    }
}

fn renderNew(arena: std.mem.Allocator, err: *std.Io.Writer, source: zxsh.Source, diagnostics: []const diag.Diagnostic, report: *LintReport) !void {
    var first = true;
    for (diagnostics) |finding| {
        var rendered: std.Io.Writer.Allocating = .init(arena);
        try diag.render(&rendered.writer, source, finding);
        if ((try report.printed.getOrPut(arena, rendered.written())).found_existing) continue;
        if (finding.severity == .note) report.notes += 1 else if (finding.severity == .warn) report.findings += 1;
        if (!first) try err.writeByte('\n');
        first = false;
        try err.writeAll(rendered.written());
    }
}

fn lintChecked(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, path: []const u8, original: []const u8, source: zxsh.Source, analysis: *const zxsh.Analysis, discovery: *Discovery, command: Command, report: *LintReport, rejected_diagnostics: []const diag.Diagnostic, notes: []const diag.Diagnostic) !Result {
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
    var dead_code: std.ArrayList(diag.Diagnostic) = .empty;
    for (notes) |note| if (std.mem.eql(u8, note.code, "lint.dead-code")) try dead_code.append(arena, note);
    var first_round = true;
    var changed = false;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    try seen.put(arena, candidate, {});
    for (0..64) |_| {
        const findings = try discovery.filterLintFindings(current_source, try std.mem.concat(arena, zxsh.diag.Diagnostic, &.{
            try xsht_lint.Findings.collectGatedState(arena, current_source, current_analysis, infer_returns, keyed, first_round and rejected_diagnostics.len != 0),
            try xsht_lint.Findings.collectReachability(arena, current_source, current_analysis),
            if (first_round) dead_code.items else &.{},
        }));
        var edits: std.ArrayList(diag.SourceEdit) = .empty;
        var converted = false;
        for (findings) |finding| {
            if (!try appendFixEdits(arena, &edits, finding, @intCast(candidate.len))) continue;
            if (std.mem.eql(u8, finding.code, "lint.prefer-as-conversion")) converted = true;
        }
        if (edits.items.len == 0) {
            if (first_round and rejected_diagnostics.len != 0) {
                try renderNew(arena, err, current_source, rejected_diagnostics, report);
                return .{ .status = .rejected };
            }
            if (!changed) {
                for (findings) |finding| if (!finding.hasFix()) try renderNew(arena, err, current_source, &.{finding}, report);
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
            try renderNew(arena, err, checked.rejected.source, checked.rejected.diagnostics, report);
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

fn prepareAnalyzed(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, path: []const u8, text: []const u8, analysis: ?*zxsh.Analysis) !?zxsh.Prepared {
    return switch (try zxsh.prepareScriptAnalyzed(arena, io, env, path, text, .lint, analysis)) {
        .prepared => |prepared| prepared,
        .project_error => |message| {
            try err.print("xsht: {s}\n", .{message});
            return null;
        },
    };
}

/// Drops the parentheses at the ends of `span` and the blanks inside them, which
/// would otherwise end a statement at a line break or join two words.
pub fn removeParens(arena: std.mem.Allocator, edits: *std.ArrayList(zxsh.diag.SourceEdit), text: []const u8, span: @import("source.zig").Span) !void {
    var first = span.start + 1;
    while (first + 1 < span.end and std.ascii.isWhitespace(text[first])) first += 1;
    var last = span.end - 1;
    // A comment needs the line break after it.
    if (std.mem.indexOfScalar(u8, text[first..last], '#') == null) {
        while (last > first and std.ascii.isWhitespace(text[last - 1])) last -= 1;
    }
    const joins = span.start > 0 and isWord(text[span.start - 1]) and isWord(text[first]);
    // What follows on the same line stays a word of its own: `(r)in [1]`, `(c)-1`.
    const next: u8 = if (span.end < text.len) text[span.end] else '\n';
    const parts = if (last < span.end - 1)
        !std.ascii.isWhitespace(next) and std.mem.indexOfScalar(u8, ")]},;.?[(", next) == null
    else
        isWord(text[last - 1]) and (isWord(next) or next == '-');
    try edits.appendSlice(arena, &.{
        .{ .span = .{ .start = span.start, .end = first }, .replacement = if (joins) " " else "" },
        .{ .span = .{ .start = last, .end = span.end }, .replacement = if (parts) " " else "" },
    });
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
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
                        try removeParens(arena, &removals, candidate, diagnostic.span);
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
    sortEdits(edits);
    return applySortedEdits(arena, original, edits);
}

fn sortEdits(edits: []diag.SourceEdit) void {
    std.mem.sort(diag.SourceEdit, edits, {}, struct {
        fn lessThan(_: void, a: diag.SourceEdit, b: diag.SourceEdit) bool {
            return a.span.start < b.span.start or (a.span.start == b.span.start and a.span.end < b.span.end);
        }
    }.lessThan);
}

fn applySortedEdits(arena: std.mem.Allocator, original: []const u8, edits: []const diag.SourceEdit) !?[]const u8 {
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

test "lint validates syntax and record migrations in memory before replacing any module" {
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const entry = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ entry, "main.xsh" });
    const header = "##! Choices.\n## Select.\n";
    const module = header ++ "export type Choice = Selected(Int) | Empty # café\n";
    const prefix = "use choice as c\ntype Name = {name: Str}\n";
    const fixable = prefix ++ "let _ = record.require({name: \"café\"}, {name: \"Str\"})? # kept\n";
    const env: std.process.Environ.Map = .init(arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "choice.xsh", .data = module });
    for ([_][]const u8{
        fixable ++ "let broken: Int = \"bad\"\n",
        prefix ++ "let _ = record.require({name: 7}, {name: \"Str\"})?\n",
        prefix ++ "let _ = record.require({name: \"ok\"}, # kept\n  {name: \"Str\"})?\n",
    }) |original| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = original });
        var err: std.Io.Writer.Allocating = .init(arena);
        const result = try run(arena, testing.io, &env, &err.writer, .lint_fix, path);
        try testing.expect(result == .status and result.status != .ok);
        try testing.expectEqualStrings(module, try tmp.dir.readFileAlloc(testing.io, "choice.xsh", arena, .limited(4096)));
        try testing.expectEqualStrings(original, try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096)));
    }
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = fixable });
    var err: std.Io.Writer.Allocating = .init(arena);
    const result = try run(arena, testing.io, &env, &err.writer, .lint_fix, path);
    try testing.expectEqualStrings("", err.written());
    try testing.expectEqual(Exit.ok, result.status);
    try testing.expectEqualStrings(header ++ "export enum Choice { Selected(Int) , Empty } # café\n", try tmp.dir.readFileAlloc(testing.io, "choice.xsh", arena, .limited(4096)));
    try testing.expectEqualStrings(prefix ++ "let _ = {name: \"café\"}.require(Name)? # kept\n", try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096)));
}

test "lint carries the input through a chain of single-use call arguments" {
    const testing = std.testing;
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fs.path.join(arena, &.{ try tmp.dir.realPathFileAlloc(testing.io, ".", arena), "main.xsh" });
    const env: std.process.Environ.Map = .init(arena);
    const input =
        \\pure inc(n: Int) -> Int { n + 1 }
        \\pure add(a: Int, b: Int) -> Int { a + b }
        \\let x = inc(2)
        \\let y = add(8, b: x)
        \\let z = inc(y)
        \\let fixed: Int = inc(5)
        \\let result = add(fixed, z)
        \\print $result
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = input });
    var err: std.Io.Writer.Allocating = .init(arena);
    const result = try run(arena, testing.io, &env, &err.writer, .lint_fix, path);
    try testing.expectEqual(Exit.ok, result.status);
    const fixed = try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096));
    try testing.expect(std.mem.indexOf(u8, fixed, "let z = inc(2) |> add(8, b: _) |> inc(_)") != null);
    try testing.expect(std.mem.indexOf(u8, fixed, "let fixed: Int = inc(5)") != null);
    const repeated = try run(arena, testing.io, &env, &err.writer, .lint_fix, path);
    try testing.expectEqual(Exit.ok, repeated.status);
    try testing.expectEqualStrings(fixed, try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096)));
}

test "imported membership fixes recheck the consumer before writing the module" {
    const testing = std.testing;
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ root, "main.xsh" });
    const header = "##! Membership.\n## Check a word.\nexport pure present(s: Str) -> Bool { return ";
    const module = header ++ "s.contains(\"café\") }\n";
    const entry = "use words\nassert words.present(\"café\")\n";
    const env: std.process.Environ.Map = .init(arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "words.xsh", .data = module });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = entry ++ "let broken: Int = \"bad\"\n" });
    var errors: std.Io.Writer.Allocating = .init(arena);
    const rejected = try run(arena, testing.io, &env, &errors.writer, .lint_fix, path);
    try testing.expectEqual(Exit.rejected, rejected.status);
    try testing.expectEqualStrings(module, try tmp.dir.readFileAlloc(testing.io, "words.xsh", arena, .limited(4096)));
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = entry });
    for (0..2) |_| {
        var err: std.Io.Writer.Allocating = .init(arena);
        const result = try run(arena, testing.io, &env, &err.writer, .lint_fix, path);
        try testing.expectEqualStrings("", err.written());
        try testing.expectEqual(Exit.ok, result.status);
        try testing.expectEqualStrings(header ++ "\"café\" in s }\n", try tmp.dir.readFileAlloc(testing.io, "words.xsh", arena, .limited(4096)));
    }
}
