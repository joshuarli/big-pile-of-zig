//! Names a `use` that a file may lack: a note on the first diagnostic about each
//! name written as `namespace.member` that nothing declares, and, where the import
//! would load a module that exports the member, `check.missing-import` with the edit
//! that adds it.
const std = @import("std");
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const loader = @import("loader.zig");
const Source = @import("source.zig").Source;
const Span = @import("source.zig").Span;

const Undeclared = struct { file: usize, namespace: []const u8, member: []const u8 };

fn word(text: []const u8) []const u8 {
    for (text, 0..) |byte, end| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return text[0..end];
    return text;
}

fn undeclared(source: Source, finding: diag.Diagnostic) ?Undeclared {
    const unresolved = std.mem.eql(u8, finding.code, "check.unresolved-name");
    if (!unresolved and !std.mem.eql(u8, finding.code, "check.unknown-namespace")) return null;
    const file = for (source.files, 0..) |file, index| {
        if (finding.span.start >= file.start and finding.span.end <= file.end) break index;
    } else return null;
    const text = source.text[finding.span.start..source.files[file].end];
    const dot = std.mem.indexOfScalar(u8, text, '.') orelse return null;
    const namespace = text[0..dot];
    if (if (unresolved) !std.mem.eql(u8, source.slice(finding.span), namespace) else word(namespace).len != namespace.len) return null;
    const member = word(text[dot + 1 ..]);
    if (member.len == 0 or !std.ascii.isAlphabetic(member[0])) return null;
    return .{ .file = file, .namespace = namespace, .member = member };
}

/// Adds the `use` a file may be missing to its first diagnostic about each such
/// name. A name whose own `use` found no module is left to that diagnostic.
pub fn note(arena: std.mem.Allocator, source: Source, diagnostics: []diag.Diagnostic) error{OutOfMemory}!void {
    var noted: std.ArrayList(Undeclared) = .empty;
    defer noted.deinit(arena);
    for (diagnostics) |*finding| {
        if (finding.note != null or finding.additional_notes.len != 0 or finding.help != null or finding.hasFix()) continue;
        const name = undeclared(source, finding.*) orelse continue;
        const known = for (noted.items) |earlier| {
            if (earlier.file == name.file and std.mem.eql(u8, earlier.namespace, name.namespace)) break true;
        } else for (diagnostics) |other| {
            if (!std.mem.eql(u8, other.code, "check.unknown-module") or source.fileAt(other.span.start).start != source.files[name.file].start) continue;
            const written = std.mem.trimEnd(u8, source.slice(other.span), " \t\r\n");
            const start = if (std.mem.lastIndexOfAny(u8, written, " .")) |at| at + 1 else 0;
            if (std.mem.eql(u8, written[start..], name.namespace)) break true;
        } else false;
        if (known) continue;
        try noted.append(arena, name);
        finding.note = try std.fmt.allocPrint(arena, "nothing in this file is named `{s}`; if it is a module, add `use {s}`", .{ name.namespace, name.namespace });
    }
}

/// The diagnostics with the imports that would load. The first one about each
/// namespace takes the edit.
pub fn offer(arena: std.mem.Allocator, io: std.Io, cwd: []const u8, module_path: ?[]const u8, loaded: loader.Loaded, diagnostics: []const diag.Diagnostic) error{ OutOfMemory, SourceTooLarge }![]const diag.Diagnostic {
    var offered: []diag.Diagnostic = &.{};
    var tried: std.ArrayList(struct { name: Undeclared, exports: []const []const u8 }) = .empty;
    for (diagnostics, 0..) |finding, index| {
        if (finding.help != null or finding.hasFix()) continue;
        const name = undeclared(loaded.source, finding) orelse continue;
        const supplied = for (tried.items) |*earlier| {
            if (earlier.name.file == name.file and std.mem.eql(u8, earlier.name.namespace, name.namespace)) break &earlier.exports;
        } else blk: {
            try tried.append(arena, .{ .name = name, .exports = try exports(arena, io, cwd, module_path, loaded, name) });
            break :blk &tried.items[tried.items.len - 1].exports;
        };
        for (supplied.*) |exported| {
            if (std.mem.eql(u8, exported, name.member)) break;
        } else continue;
        supplied.* = &.{};
        if (offered.len == 0) offered = try arena.dupe(diag.Diagnostic, diagnostics);
        const at, const on_import = firstCode(loaded.source.text[loaded.source.files[name.file].start..loaded.source.files[name.file].end]);
        const start = loaded.source.files[name.file].start + at;
        const found = &offered[index];
        const line = try std.fmt.allocPrint(arena, "use {s}\n{s}", .{ name.namespace, if (on_import) "" else "\n" });
        found.code = "check.missing-import";
        found.message = try std.fmt.allocPrint(arena, "module `{s}` is not imported", .{name.namespace});
        found.note = null;
        found.additional_notes = &.{};
        found.help = try std.fmt.allocPrint(arena, "add `use {s}` at the top of the file -> {s}", .{ name.namespace, line });
        found.fix_edit = .{ .span = .{ .start = start, .end = start }, .replacement = line, .exact = true };
    }
    return if (offered.len == 0) diagnostics else offered;
}

/// What the `use` would supply: nothing where the file already has that name, or
/// where the module does not load or imports the file itself.
fn exports(arena: std.mem.Allocator, io: std.Io, cwd: []const u8, module_path: ?[]const u8, loaded: loader.Loaded, name: Undeclared) error{ OutOfMemory, SourceTooLarge }![]const []const u8 {
    const importer = loaded.parsed[name.file].program orelse return &.{};
    for (importer.stmts) |statement| if (declares(statement, name.namespace)) return &.{};
    const entry = try std.fmt.allocPrint(arena, "use {s}\n", .{name.namespace});
    const candidate = switch (try loader.load(arena, io, cwd, loaded.files[name.file].import_path, entry, module_path)) {
        .loaded => |found| found,
        .project_error => return &.{},
    };
    if (candidate.files[0].imports.len != 1 or candidate.files[0].imports[0] != .module) return &.{};
    for (candidate.files, candidate.parsed) |file, parsed| {
        if (file.invalid_utf8_offset != null or parsed.diagnostics.len != 0) return &.{};
        for (file.imports) |target| switch (target) {
            .module => |index| if (index == 0) return &.{},
            .standard => {},
            .missing, .read_error, .cycle => return &.{},
        };
    }
    var names: std.ArrayList([]const u8) = .empty;
    const module = candidate.parsed[candidate.files[0].imports[0].module].program orelse return &.{};
    for (module.stmts) |statement| switch (statement.kind) {
        .func => |function| if (function.exported) try names.append(arena, function.name),
        .let => |binding| if (binding.exported) {
            if (binding.name) |bound| try names.append(arena, bound);
        },
        .type_decl => |declared| if (declared.exported) {
            try names.append(arena, declared.name);
            if (declared.value.variants) |variants| try names.appendSlice(arena, variants);
        },
        else => {},
    };
    return names.items;
}

fn declares(statement: *const ast.Stmt, name: []const u8) bool {
    return switch (statement.kind) {
        .use => |import| std.mem.eql(u8, import.alias, name) or std.mem.eql(u8, import.segments[import.segments.len - 1], name),
        .func => |function| std.mem.eql(u8, function.name, name),
        .type_decl => |declared| std.mem.eql(u8, declared.name, name),
        .let => |binding| if (binding.fields) |fields| binds(fields, name) else binding.name != null and std.mem.eql(u8, binding.name.?, name),
        else => false,
    };
}

fn binds(fields: []const ast.BindingField, name: []const u8) bool {
    for (fields) |field| switch (field.target) {
        .name => |bound| if (bound != null and std.mem.eql(u8, bound.?, name)) return true,
        .record => |nested| if (binds(nested, name)) return true,
    };
    return false;
}

/// Where the first statement of a file starts, before its doc comment, and whether
/// that statement is an import.
fn firstCode(text: []const u8) struct { u32, bool } {
    var offset: usize = 0;
    var doc: ?usize = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const code = std.mem.trimStart(u8, line, " \t\r");
        if (std.mem.startsWith(u8, code, "##") and !std.mem.startsWith(u8, code, "##!")) {
            if (doc == null) doc = offset;
        } else if (code.len != 0 and code[0] != '#') {
            return .{ @intCast(doc orelse offset), std.mem.startsWith(u8, code, "use ") };
        }
        offset = @min(text.len, offset + line.len + 1);
    }
    return .{ @intCast(offset), false };
}
