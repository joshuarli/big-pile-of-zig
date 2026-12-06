//! The signature-CLI entry projections Rust XSH prepares before the whole
//! script (`project_cli_entry` in src/syntax/arena.rs at the compatibility
//! target). A projection keeps the entry's declarations, empties the bodies of
//! the `cli main` entries it does not select and drops the imports the kept
//! body does not spell. It applies only to an entry whose top level holds
//! nothing but imports, `cli main` entries, constants and type declarations,
//! and whose declarations spell no import name. The projected text keeps every
//! byte offset: dropped text becomes spaces, newlines stay.

const std = @import("std");
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const parser = @import("parser.zig");
const source_mod = @import("source.zig");

pub const Projection = union(enum) {
    /// The last argument asks for help: every entry body and import goes.
    declared_help,
    /// `# xsh: selected-cli`: prepare the interface to route the arguments.
    interface,
    /// The entry the arguments select, by its command path.
    command: []const []const u8,
};

/// Whether the leading comment block of `text` opts into selected-CLI
/// preparation.
pub fn selectedCli(text: []const u8) bool {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len != 0 and line[0] != '#') return false;
        if (std.mem.eql(u8, line, "# xsh: selected-cli")) return true;
    }
    return false;
}

/// `text` under `projection`, or null when the entry cannot be projected.
pub fn project(arena: std.mem.Allocator, path: []const u8, text: []const u8, projection: Projection) error{ OutOfMemory, SourceTooLarge }!?[]const u8 {
    const source = try source_mod.Source.init(arena, path, text);
    var scratch: diag.List = .{ .arena = arena };
    const program = try parser.parse(arena, source, &scratch);
    if (scratch.has()) return null;

    const Import = struct { span: source_mod.Span, name: []const u8 };
    var imports: std.ArrayList(Import) = .empty;
    var declarations: std.ArrayList([]const u8) = .empty;
    var emptied: std.ArrayList(source_mod.Span) = .empty;
    var custom_help = false;
    var selected_body: ?[]const u8 = null;
    for (program.stmts) |stmt| {
        const interface_end = switch (stmt.kind) {
            .use => |import| {
                for (imports.items) |previous| if (std.mem.eql(u8, previous.name, import.alias)) return null;
                try imports.append(arena, .{ .span = stmt.span, .name = import.alias });
                continue;
            },
            .func => |func| end: {
                if (!func.cli) return null;
                custom_help = custom_help or func.cli_metadata != null;
                const body = func.body.span;
                const selected = switch (projection) {
                    .command => |command| samePath(func.cli_path, command),
                    else => false,
                };
                if (selected) selected_body = text[body.start..body.end] else try emptied.append(arena, body);
                break :end body.start;
            },
            .let => |binding| if (binding.constant and !binding.exported) stmt.span.end else return null,
            .type_decl => |declaration| if (!declaration.exported) stmt.span.end else return null,
            else => return null,
        };
        try declarations.append(arena, text[stmt.span.start..interface_end]);
    }
    switch (projection) {
        .declared_help => if (!custom_help) return null,
        .command => if (selected_body == null) return null,
        .interface => {},
    }

    const projected = try arena.dupe(u8, text);
    for (imports.items) |import| {
        for (declarations.items) |declaration| if (std.mem.indexOf(u8, declaration, import.name) != null) return null;
        const kept = if (selected_body) |body| std.mem.indexOf(u8, body, import.name) != null else false;
        if (!kept) blank(projected[import.span.start..import.span.end]);
    }
    for (emptied.items) |body| blank(projected[body.start + 1 .. body.end - 1]);
    return projected;
}

fn samePath(declared: []const []const u8, selected: []const []const u8) bool {
    if (declared.len != selected.len) return false;
    for (declared, selected) |left, right| if (!std.mem.eql(u8, left, right)) return false;
    return true;
}

fn blank(bytes: []u8) void {
    for (bytes) |*byte| if (byte.* != '\n') {
        byte.* = ' ';
    };
}
