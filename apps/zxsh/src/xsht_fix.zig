//! `xsht lint --fix` on one script, as Rust XSH does it: every round applies
//! the edits that do not overlap and checks the whole program again. Every other
//! byte stays as it was written. A text that checks worse than the script did is
//! never written.
const std = @import("std");
const zxsh = @import("zxsh.zig");
const diag = zxsh.diag;
const Span = @import("source.zig").Span;
const handler_tools = @import("handler_tools.zig");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const xsht_format = @import("xsht_format.zig");
const xsht_lint = @import("xsht_lint.zig");
const Discovery = @import("xsht_discovery.zig").Discovery;

pub const Options = struct {
    only: []const []const u8 = &.{},
    /// The script is here only because another one imports it.
    imported: bool = false,
};

/// What a script's fixes come to: the exit code, and the text to write, if any.
pub const Outcome = struct { status: u8, text: ?[]const u8 = null };

/// What the command printed, once each, whichever script it belongs to.
pub const Report = struct {
    arena: std.mem.Allocator,
    printed: std.StringHashMapUnmanaged(void) = .empty,
    findings: usize = 0,
    notes: usize = 0,
    /// The files, by their canonical path, of the programs that had an old
    /// spelling. Nothing but that is changed in them.
    migrating: std.StringHashMapUnmanaged(void) = .empty,
    /// Those of them that had the old spelling themselves.
    rewritten: std.StringHashMapUnmanaged(void) = .empty,
    /// What the check of a script found in its modules, by their canonical path.
    modules: std.StringHashMapUnmanaged(std.ArrayList([]const u8)) = .empty,

    pub fn note(self: *Report, files: *std.StringHashMapUnmanaged(void), path: []const u8) !void {
        const entry = try files.getOrPut(self.arena, path);
        if (!entry.found_existing) entry.key_ptr.* = try self.arena.dupe(u8, path);
    }

    fn show(self: *Report, err: *std.Io.Writer, source: zxsh.Source, diagnostics: []const diag.Diagnostic) !void {
        for (diagnostics) |finding| {
            var rendered: std.Io.Writer.Allocating = .init(self.arena);
            try diag.render(&rendered.writer, source, finding);
            if (!try self.once(err, rendered.written())) continue;
            if (finding.severity == .note) self.notes += 1 else if (finding.severity == .warn) self.findings += 1;
        }
    }

    /// Prints a finding, unless the command did before.
    fn once(self: *Report, err: *std.Io.Writer, rendered: []const u8) !bool {
        if ((try self.printed.getOrPut(self.arena, rendered)).found_existing) return false;
        try err.writeAll(rendered);
        return true;
    }
};

const Checked = struct {
    source: zxsh.Source,
    analysis: *const zxsh.Analysis,
    /// What the checker found, without the notes that are lint findings.
    checks: []const diag.Diagnostic,
    dead_code: []const diag.Diagnostic,

    fn clean(self: Checked) bool {
        for (self.checks) |finding| if (!spelling(finding)) return false;
        return true;
    }
};

const Fixer = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    env: *const std.process.Environ.Map,
    err: *std.Io.Writer,
    discovery: *Discovery,
    path: []const u8,
    options: Options,
    report: *Report,

    /// The checker's view of `prepared`, or null where the text does not parse.
    fn checkedBy(work: std.mem.Allocator, prepared: zxsh.Prepared, analysis: *const zxsh.Analysis) !?Checked {
        const source, const facts, const diagnostics = switch (prepared) {
            .program => |p| .{ p.source, analysis, p.notes },
            .rejected => |*r| .{ r.source, if (r.analysis) |*rejected| rejected else return null, r.diagnostics },
        };
        const kept = try work.create(zxsh.Analysis);
        kept.* = facts.*;
        var checks: std.ArrayList(diag.Diagnostic) = .empty;
        var dead_code: std.ArrayList(diag.Diagnostic) = .empty;
        for (diagnostics) |finding| try (if (std.mem.eql(u8, finding.code, "lint.dead-code")) &dead_code else &checks).append(work, finding);
        return .{ .source = source, .analysis = kept, .checks = checks.items, .dead_code = dead_code.items };
    }

    fn lint(self: *Fixer, work: std.mem.Allocator, script: Checked, round: usize) ![]const diag.Diagnostic {
        const only = self.options.only;
        const infer_returns = try self.discovery.inferPureReturns(self.path) or
            (named(only, "lint.prefer-inferred-pure-return") and !try self.discovery.annotateIncludesReturns(self.path));
        var keyed = try self.discovery.checkedKeyedRules(self.env, self.path, only);
        // Rust judges a module within the script that imports it, and what it
        // has changed of the module as a script of its own.
        keyed.imported = self.options.imported and round == 0;
        keyed.module = self.options.imported;
        keyed.check_noted = !script.clean();
        for (script.checks) |finding| {
            if (finding.severity == .err) keyed.check_failures += 1;
        }
        const all = try self.discovery.filterLintFindings(script.source, try std.mem.concat(work, diag.Diagnostic, &.{
            try xsht_lint.Findings.collectGatedState(work, script.source, script.analysis, infer_returns, keyed, false),
            try xsht_lint.Findings.collectReachability(work, script.source, script.analysis),
            script.dead_code,
        }));
        if (only.len == 0) return all;
        var selected: std.ArrayList(diag.Diagnostic) = .empty;
        for (all) |finding| if (named(only, finding.code)) try selected.append(work, finding);
        return selected.items;
    }

    /// The checker findings that this run reports.
    fn selectedChecks(self: *Fixer, work: std.mem.Allocator, checks: []const diag.Diagnostic) ![]const diag.Diagnostic {
        const only = self.options.only;
        if (only.len == 0) return checks;
        var selected: std.ArrayList(diag.Diagnostic) = .empty;
        for (checks) |finding| {
            const alias = lintCode(finding.code);
            if (selects(only, finding) or (alias != null and named(only, alias.?))) try selected.append(work, finding);
        }
        return selected.items;
    }

    /// `text` with `edits`, or null where none of them can be made without
    /// losing a comment. Of two that overlap, the one that starts first is made
    /// and the other waits for the next round. `written` gets the places of the
    /// replacements in the new text.
    fn edited(work: std.mem.Allocator, text: []const u8, edits: []diag.SourceEdit, written: *std.ArrayList(Span)) !?[]const u8 {
        std.mem.sort(diag.SourceEdit, edits, {}, struct {
            fn before(_: void, a: diag.SourceEdit, b: diag.SourceEdit) bool {
                if (a.span.start != b.span.start) return a.span.start < b.span.start;
                if (a.span.end != b.span.end) return a.span.end > b.span.end;
                return std.mem.lessThan(u8, a.replacement, b.replacement);
            }
        }.before);
        var rewritten: std.ArrayList(u8) = .empty;
        var copied: u32 = 0;
        var kept_end: u32 = 0;
        var applied = false;
        for (edits) |edit| {
            if (edit.span.start < kept_end or edit.span.start > edit.span.end or edit.span.end > text.len) continue;
            kept_end = @max(edit.span.end, edit.span.start + 1);
            if (!try keepsComments(work, text[edit.span.start..edit.span.end], edit.replacement)) continue;
            try rewritten.appendSlice(work, text[copied..edit.span.start]);
            const start: u32 = @intCast(rewritten.items.len);
            try rewritten.appendSlice(work, edit.replacement);
            try written.append(work, .{ .start = start, .end = @intCast(rewritten.items.len) });
            copied = edit.span.end;
            applied = true;
        }
        if (!applied) return null;
        try rewritten.appendSlice(work, text[copied..]);
        return rewritten.items;
    }

    /// `text` without the needless parentheses inside `places`, which a rule
    /// writes around what it puts together.
    fn ungrouped(self: *Fixer, work: std.mem.Allocator, text: []const u8, places: []Span) ![]const u8 {
        for (places) |place| {
            if (std.mem.indexOfScalar(u8, text[place.start..place.end], '(') != null) break;
        } else return text;
        var candidate = text;
        while (true) {
            var analysis: zxsh.Analysis = undefined;
            const facts = switch (try zxsh.prepareScriptAnalyzed(work, self.io, self.env, self.path, candidate, .lint, &analysis)) {
                .prepared => |prepared| switch (prepared) {
                    .program => analysis.facts,
                    .rejected => |rejected| (rejected.analysis orelse return candidate).facts,
                },
                .project_error => return candidate,
            };
            var removals: std.ArrayList(diag.SourceEdit) = .empty;
            for (facts.redundant_parens.items) |finding| {
                for (places) |place| {
                    if (finding.span.start >= place.start and finding.span.end <= place.end) break;
                } else continue;
                try appendEdits(work, &removals, finding, candidate, &.{});
            }
            var removed: std.ArrayList(Span) = .empty;
            const shorter = (try edited(work, candidate, removals.items, &removed)) orelse return candidate;
            for (places) |*place| {
                // What went before the place, and what went inside it.
                var before: u32 = 0;
                var inside: u32 = 0;
                var kept_end: u32 = 0;
                for (removals.items) |removal| {
                    if (removal.span.start < kept_end) continue;
                    kept_end = removal.span.end;
                    const less = removal.span.end - removal.span.start - @as(u32, @intCast(removal.replacement.len));
                    if (removal.span.end <= place.start) before += less else if (removal.span.start >= place.start and removal.span.end <= place.end) inside += less;
                }
                place.* = .{ .start = place.start - before, .end = place.end - before - inside };
            }
            candidate = shorter;
        }
    }

    fn apply(self: *Fixer, work: std.mem.Allocator, text: []const u8, edits: []diag.SourceEdit) !?[]const u8 {
        var written: std.ArrayList(Span) = .empty;
        const rewritten = (try edited(work, text, edits, &written)) orelse return null;
        const fixed = try self.ungrouped(work, rewritten, written.items);
        return fixed;
    }

    fn run(self: *Fixer, original: []const u8, prepared: zxsh.Prepared, analysis: *const zxsh.Analysis) !Outcome {
        const first = (try checkedBy(self.arena, prepared, analysis)) orelse {
            try self.report.show(self.err, prepared.rejected.source, prepared.rejected.diagnostics);
            return .{ .status = 2 };
        };
        if (!self.options.imported) try self.leaveModuleErrors(first);
        return self.converge(original, first);
    }

    fn converge(self: *Fixer, original: []const u8, first: Checked) !Outcome {
        // A module's errors are its own to report. They stop a fix of this script
        // only where the script had no such finding itself.
        const own = try self.arena.dupe(diag.Diagnostic, first.checks);
        var own_count: usize = 0;
        for (own) |finding| if (finding.span.start < first.source.files[0].end) {
            own[own_count] = finding;
            own_count += 1;
        };
        var allowed = try signatures(self.arena, own[0..own_count]);
        // The checker cannot judge what a module gives that the script does not
        // import. An import is added alone, and the later rounds answer to what the
        // checker then finds, which the run reports whether it was selected or not.
        var importing = false;
        var before_import: ?Signatures = null;
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        try seen.put(self.arena, original, {});
        var candidate = original;
        var state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer state.deinit();
        var script = first;
        for (0..64) |round| {
            const work = if (round == 0) self.arena else state.allocator();
            const findings = try self.lint(work, script, round);
            var checks = try self.selectedChecks(work, if (round == 0) own[0..own_count] else script.checks);
            if (before_import) |known| checks = try std.mem.concat(work, diag.Diagnostic, &.{ checks, try self.revealed(work, known, script.checks) });
            var edits: std.ArrayList(diag.SourceEdit) = .empty;
            if (round == 0) for (checks) |finding| {
                if (std.mem.eql(u8, finding.code, "check.missing-import")) try appendEdits(work, &edits, finding, candidate, self.options.only);
            };
            importing = edits.items.len != 0;
            if (!importing) for (findings) |finding| try appendEdits(work, &edits, finding, candidate, self.options.only);
            if (!importing) for (checks) |finding| try appendEdits(work, &edits, finding, candidate, self.options.only);
            if (edits.items.len == 0) return if (round == 0) self.unfixed(script, checks, findings) else self.finish(script.source, checks, candidate);
            const next = (try self.apply(work, candidate, edits.items)) orelse {
                try self.report.show(self.err, script.source, findings);
                try self.err.print("xsht: no fix was applied to {s}: each fix replaces text holding a comment that it would not keep\n", .{self.path});
                return .{ .status = 1 };
            };
            if (std.mem.eql(u8, next, candidate)) return if (round == 0) self.unfixed(script, checks, &.{}) else self.finish(script.source, checks, candidate);
            candidate = try self.arena.dupe(u8, next);
            if ((try seen.getOrPut(self.arena, candidate)).found_existing) {
                try self.err.print("xsht: safe fixes for {s} do not converge\n", .{self.path});
                return .{ .status = 2 };
            }
            _ = state.reset(.retain_capacity);
            const fresh = try state.allocator().create(zxsh.Analysis);
            const again = switch (try zxsh.prepareScriptAnalyzed(state.allocator(), self.io, self.env, self.path, candidate, .lint, fresh)) {
                .prepared => |again| again,
                .project_error => |message| {
                    try self.err.print("xsht: {s}\n", .{message});
                    return .{ .status = 2 };
                },
            };
            script = (try checkedBy(state.allocator(), again, fresh)) orelse return self.refused(again.rejected.source, again.rejected.diagnostics);
            if (importing) {
                before_import = allowed;
                allowed = .empty;
                for (script.checks) |finding| {
                    const entry = try allowed.getOrPutValue(self.arena, try signature(self.arena, finding), 0);
                    entry.value_ptr.* += 1;
                }
            } else if (!try preserved(state.allocator(), allowed, script.checks)) return self.refused(script.source, script.checks);
        }
        try self.err.print("xsht: safe fixes for {s} exceeded the convergence limit\n", .{self.path});
        return .{ .status = 2 };
    }

    /// The findings of `checks` that `known` does not hold and the run did not select.
    fn revealed(self: *Fixer, work: std.mem.Allocator, known: Signatures, checks: []const diag.Diagnostic) ![]const diag.Diagnostic {
        var found: std.ArrayList(diag.Diagnostic) = .empty;
        var counts: Signatures = .empty;
        for (checks) |finding| {
            const entry = try counts.getOrPutValue(work, try signature(work, finding), 0);
            entry.value_ptr.* += 1;
            if (entry.value_ptr.* > (known.get(entry.key_ptr.*) orelse 0) and !selects(self.options.only, finding)) try found.append(work, finding);
        }
        return found.items;
    }

    /// Keeps the errors that the check of this script finds in its modules, for
    /// the module to report: some of them only show in a script that imports it.
    fn leaveModuleErrors(self: *Fixer, script: Checked) !void {
        const kept = self.report.arena;
        for (try self.selectedChecks(self.arena, script.checks)) |finding| {
            if (finding.severity != .err or finding.hasFix() or spelling(finding) or lintCode(finding.code) != null) continue;
            const file = for (script.source.files[1..]) |file| {
                if (finding.span.start >= file.start and finding.span.start < file.end) break file;
            } else continue;
            var rendered: std.Io.Writer.Allocating = .init(kept);
            try diag.render(&rendered.writer, script.source, finding);
            const entry = try self.report.modules.getOrPutValue(kept, try self.canonical(kept, file.path), .empty);
            try entry.value_ptr.append(kept, rendered.written());
        }
    }

    /// Reports what a script that imports this module left for it.
    fn showLeft(self: *Fixer) !u8 {
        const left = self.report.modules.get(try self.canonical(self.arena, self.path)) orelse return 0;
        for (left.items) |rendered| _ = try self.report.once(self.err, rendered);
        return 2;
    }

    fn canonical(self: *Fixer, arena: std.mem.Allocator, path: []const u8) ![]const u8 {
        return std.Io.Dir.cwd().realPathFileAlloc(self.io, path, arena) catch try arena.dupe(u8, path);
    }

    /// A fixed text that has an error the script did not have: the reason is
    /// shown for each script that it stops.
    fn refused(self: *Fixer, source: zxsh.Source, diagnostics: []const diag.Diagnostic) !Outcome {
        try diag.renderAll(self.err, source, diagnostics);
        return .{ .status = 2 };
    }

    fn finish(self: *Fixer, source: zxsh.Source, checks: []const diag.Diagnostic, text: []const u8) !Outcome {
        try self.report.show(self.err, source, checks);
        return .{ .status = if (checks.len == 0) 0 else 2, .text = text };
    }

    /// The script has findings and no edit for any of them.
    fn unfixed(self: *Fixer, script: Checked, checks: []const diag.Diagnostic, findings: []const diag.Diagnostic) !Outcome {
        var shown: std.ArrayList(diag.Diagnostic) = .empty;
        var status: u8 = if (self.options.imported) try self.showLeft() else 0;
        for (checks) |finding| {
            if (spelling(finding)) continue;
            try shown.append(self.arena, finding);
            const mapped = lintCode(finding.code) orelse {
                if (finding.severity == .err) status = 2 else if (finding.severity == .warn) status = @max(status, 1);
                continue;
            };
            const last = &shown.items[shown.items.len - 1];
            last.code = mapped;
            last.severity = .warn;
            last.primary_marker = '^';
            status = @max(status, 1);
        }
        try shown.appendSlice(self.arena, findings);
        for (findings) |finding| if (xsht_lint.blocksLint(finding)) {
            status = @max(status, 1);
        };
        try self.report.show(self.err, script.source, shown.items);
        return .{ .status = status };
    }
};

pub fn fix(arena: std.mem.Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, discovery: *Discovery, path: []const u8, original: []const u8, prepared: zxsh.Prepared, analysis: *const zxsh.Analysis, options: Options, report: *Report) !Outcome {
    var fixer: Fixer = .{ .arena = arena, .io = io, .env = env, .err = err, .discovery = discovery, .path = path, .options = options, .report = report };
    return fixer.run(original, prepared, analysis) catch |failure| switch (failure) {
        error.DiscoveryFailed => .{ .status = 2 },
        else => failure,
    };
}

/// The `--only` name of every edit that is the one meaning of what it replaces.
pub const exact_repairs = "exact";

/// The codes whose findings `exact_repairs` reports also where one of them has two
/// readings and so no edit.
const exact_codes = [_][]const u8{
    "parse.detached-else", "parse.dollar-name", "parse.match-guard", "parse.quoted-field-label", "parse.try-expression",
    "parse.unsupported-boolean-operator", "parse.not-prefix", "check.ambiguous-grouping", "check.missing-import",
    "check.mixed-logical", "check.removed-abort", "check.removed-fs-function", "check.removed-set-function",
};

/// Whether `only` selects a finding. A named code selects all of its edits.
fn selects(only: []const []const u8, finding: diag.Diagnostic) bool {
    if (only.len == 0 or named(only, finding.code)) return true;
    if (!named(only, exact_repairs)) return false;
    if (named(&exact_codes, finding.code)) return true;
    if (finding.fix_edit) |edit| if (edit.exact) return true;
    for (finding.fix_edits) |edit| if (edit.exact) return true;
    return false;
}

/// `text` with the spellings that the parser rejects and one edit repairs, or null
/// where it has none. The edits are kept only while they leave fewer errors.
pub fn repairSpelling(work: std.mem.Allocator, path: []const u8, text: []const u8, only: []const []const u8) !?[]const u8 {
    var repaired: ?[]const u8 = null;
    var found = try parseErrors(work, path, text);
    while (found.len != 0) {
        const current = repaired orelse text;
        var edits: std.ArrayList(diag.SourceEdit) = .empty;
        for (found) |finding| {
            if (std.mem.startsWith(u8, finding.code, "parse.") and named(&exact_codes, finding.code)) try appendEdits(work, &edits, finding, current, only);
        }
        var written: std.ArrayList(Span) = .empty;
        const next = (try Fixer.edited(work, current, edits.items, &written)) orelse break;
        const left = try parseErrors(work, path, next);
        if (left.len >= found.len) break;
        found = left;
        repaired = next;
    }
    return repaired;
}

fn parseErrors(work: std.mem.Allocator, path: []const u8, text: []const u8) ![]const diag.Diagnostic {
    if (!std.unicode.utf8ValidateSlice(text)) return &.{};
    var diags: diag.List = .{ .arena = work };
    _ = try parser.parse(work, try zxsh.Source.init(work, path, text), &diags);
    return diags.ordered();
}

fn named(only: []const []const u8, code: []const u8) bool {
    return for (only) |rule| {
        if (std.mem.eql(u8, rule, code)) break true;
    } else false;
}

/// The rule that reports a checker finding under a lint name.
pub fn lintCode(code: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, code, "check.positional-error-arguments")) return "lint.positional-error-arguments";
    if (std.mem.eql(u8, code, "check.public-result-error")) return "lint.public-result-error";
    return null;
}

/// Findings about how the script is spelled, which are fixed and not counted.
pub fn spelling(finding: diag.Diagnostic) bool {
    return std.mem.eql(u8, finding.code, "check.removed-membership");
}

/// The edits of `finding` in the script itself, not in a module of it.
fn appendEdits(work: std.mem.Allocator, edits: *std.ArrayList(diag.SourceEdit), finding: diag.Diagnostic, text: []const u8, only: []const []const u8) !void {
    const alias = lintCode(finding.code);
    const all = only.len == 0 or named(only, finding.code) or (alias != null and named(only, alias.?));
    const exact = named(only, exact_repairs);
    if (all) if (finding.migration_edit) |edit| if (edit.span.end <= text.len) try edits.append(work, edit);
    if (finding.fix_edit) |edit| if ((all or (exact and edit.exact)) and edit.span.end <= text.len) try edits.append(work, edit);
    for (finding.fix_edits) |edit| if ((all or (exact and edit.exact)) and edit.span.end <= text.len) try edits.append(work, edit);
}

/// Whether `replacement` holds the comments of `replaced`, in their order.
fn keepsComments(work: std.mem.Allocator, replaced: []const u8, replacement: []const u8) !bool {
    if (!xsht_format.containsComment(replaced)) return true;
    const before = try comments(work, replaced);
    const after = try comments(work, replacement);
    if (before.len != after.len) return false;
    for (before, after) |a, b| if (!std.mem.eql(u8, a, b)) return false;
    return true;
}

fn comments(work: std.mem.Allocator, text: []const u8) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    var lex: lexer.Lexer = .init(text, 0, @intCast(text.len));
    while (true) {
        const start = lex.pos;
        const token = lex.next();
        var lines = std.mem.splitScalar(u8, text[start..token.span.start], '\n');
        while (lines.next()) |line| {
            if (std.mem.indexOfScalar(u8, line, '#')) |at| try found.append(work, std.mem.trimEnd(u8, line[at..], " \t\r"));
        }
        if (token.tag == .eof) return found.items;
    }
}

const Signatures = std.StringHashMapUnmanaged(usize);

fn signature(arena: std.mem.Allocator, finding: diag.Diagnostic) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}:{s}:{s}", .{ @tagName(finding.severity), finding.code, finding.message });
}

fn signatures(arena: std.mem.Allocator, checks: []const diag.Diagnostic) !Signatures {
    var counts: Signatures = .empty;
    for (checks) |finding| {
        const entry = try counts.getOrPutValue(arena, try signature(arena, finding), 0);
        entry.value_ptr.* += 1;
    }
    return counts;
}

/// Whether `checks` holds nothing that the script did not have.
fn preserved(work: std.mem.Allocator, allowed: Signatures, checks: []const diag.Diagnostic) !bool {
    var counts = try signatures(work, &.{});
    for (checks) |finding| {
        const entry = try counts.getOrPutValue(work, try signature(work, finding), 0);
        entry.value_ptr.* += 1;
        if (entry.value_ptr.* > (allowed.get(entry.key_ptr.*) orelse 0)) return false;
    }
    return true;
}
