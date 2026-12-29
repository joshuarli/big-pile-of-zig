//! Source-only module graph, using the same resolver and parser as execution.

const std = @import("std");
const loader = @import("loader.zig");
const diag = @import("diag.zig");

pub const help =
    \\xsht module-graph — Print the files that entry modules load as JSON
    \\
    \\Usage:
    \\  xsht module-graph --root DIR --entry MODULE [--format json]
    \\
    \\  --root DIR       Directory that holds the modules, given once
    \\  --entry MODULE   Slash path of an entry file below DIR; repeat for more entries
    \\  --format FORMAT  json, the only format and the default
    \\
    \\  Resolution:
    \\    The loader that runs a program resolves each `use`. It looks beside the
    \\    importing file and then in DIR. `XSH_MODULE_PATH` and `xsht-config.ini` take
    \\    no part, so the same files always give the same graph. Nothing is
    \\    type-checked or run.
    \\
    \\  Output:
    \\    One JSON object on stdout:
    \\
    \\    - `schema_version`: 1. A change in the meaning of a field changes it.
    \\    - `runtime_revision`: the 40-digit commit this `xsht` was built from, or
    \\      `null` for a build of a modified tree or without a recorded commit.
    \\    - `entries`: the entries, as given.
    \\    - `modules`: every file the entries load, themselves included, sorted by
    \\      `path`, its slash path below DIR. `imports` lists the file's `use`
    \\      statements in order.
    \\
    \\    Each import has its dotted `name` and a `resolution`: `standard` for a
    \\    module of this executable; `library` for an embedded `stdlib.NAME`, with
    \\    NAME in `library`; or `file`, with the `path` of an entry in `modules`.
    \\
    \\  Exit status:
    \\    0 prints the graph. 2 prints nothing on stdout and reports every problem on
    \\    stderr, each at the import that has it: a module that is missing, with the
    \\    candidate files; one that cannot be read or parsed; an import cycle; a file
    \\    that conflicts with an embedded library; an imported `cli main`. Bad
    \\    arguments also exit with 2.
    \\
    \\  Examples:
    \\    xsht module-graph --root . --entry main.xsh --entry lib/client.xsh
    \\
    \\  -h, --help  Show help
    \\
    \\See `xsht --help` for every command and help topic.
    \\
;

fn argError(err: *std.Io.Writer, comptime format: []const u8, args: anytype) !u8 {
    try err.print("xsht: " ++ format ++ "\n", args);
    return 2;
}

fn graphError(err: *std.Io.Writer, comptime format: []const u8, args: anytype) !u8 {
    try err.print("xsht module-graph: " ++ format, args);
    return 2;
}

fn plainPath(path: []const u8) bool {
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
    }
    return true;
}

const Edge = struct {
    name: []const u8,
    resolution: enum { standard, library, file },
    path: ?[]const u8 = null,
    library: ?[]const u8 = null,

    pub fn jsonStringify(self: Edge, json: anytype) !void {
        try json.beginObject();
        try json.objectField("name");
        try json.write(self.name);
        try json.objectField("resolution");
        try json.write(@tagName(self.resolution));
        if (self.path) |path| {
            try json.objectField("path");
            try json.write(path);
        }
        if (self.library) |library| {
            try json.objectField("library");
            try json.write(library);
        }
        try json.endObject();
    }
};

const Node = struct {
    path: []const u8,
    imports: []const Edge,
};

const Pending = struct { path: []const u8, id: u32 };

fn nodeLess(_: void, a: Node, b: Node) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn diagLess(_: void, a: diag.Diagnostic, b: diag.Diagnostic) bool {
    return a.span.start < b.span.start;
}

const cli_import = "`cli main` is only permitted in the entry module";

fn diagnostics(arena: std.mem.Allocator, loaded: loader.Loaded) !diag.List {
    var result: diag.List = .{ .arena = arena };
    for (loaded.files, loaded.parsed, loaded.source.files) |file, parsed, range| {
        if (file.invalid_utf8_offset) |offset| {
            const start = range.start + offset;
            try result.add(.{ .code = "source.invalid-utf8", .message = "source file is not valid UTF-8", .span = .{ .start = start, .end = start }, .label = "invalid UTF-8 starts here" });
            continue;
        }
        try result.items.appendSlice(arena, parsed.diagnostics);
        if (parsed.diagnostics.len != 0 or parsed.program == null) continue;
        var i: usize = 0;
        for (parsed.program.?.stmts) |stmt| {
            if (stmt.kind != .use) continue;
            defer i += 1;
            switch (file.imports[i]) {
                .standard => {},
                .read_error => |message| try result.add(.{ .code = "parse.module-read", .message = "failed to read module", .span = stmt.span, .label = message }),
                .missing => |paths| {
                    const quoted = try arena.alloc([]const u8, paths.len);
                    for (paths, quoted) |path, *out| out.* = try result.fmt("`{s}`", .{path});
                    const secondary = if (paths.len == 0) &.{} else try arena.dupe(diag.Secondary, &.{.{ .span = stmt.span, .label = try result.fmt("module search tried {s}", .{try std.mem.join(arena, ", ", quoted)}) }});
                    try result.add(.{ .code = "check.unknown-module", .message = "only standard modules can be imported", .span = stmt.span, .label = "unknown module", .secondary = secondary });
                },
                .cycle => try result.add(.{ .code = "parse.module-cycle", .message = "cyclic module import", .span = stmt.span, .label = "module import cycle starts here", .note = file.graph_edges[i].cycle }),
                .module => |id| {
                    const imported = loaded.parsed[id];
                    if (imported.diagnostics.len != 0 and loaded.files[id].invalid_utf8_offset == null) {
                        try result.add(.{ .code = "parse.module-load", .message = "failed to load module", .span = stmt.span, .label = try result.fmt("`{s}` has parse errors", .{loaded.files[id].display}) });
                    } else if (imported.program) |program| for (program.stmts) |decl| {
                        if (decl.kind != .func or !decl.kind.func.cli) continue;
                        try result.add(.{ .code = "check.cli-entry", .message = cli_import, .span = decl.span, .label = cli_import });
                    };
                },
            }
        }
    }
    std.sort.insertion(diag.Diagnostic, result.items.items, {}, diagLess);
    return result;
}

fn emit(arena: std.mem.Allocator, out: *std.Io.Writer, err: *std.Io.Writer, root: []const u8, entries: []const []const u8, graph: loader.RootGraph) !u8 {
    const loaded = graph.loaded;
    const findings = try diagnostics(arena, loaded);
    if (findings.has()) {
        try err.writeAll("xsht module-graph: ");
        try diag.renderAll(err, loaded.source, findings.items.items);
        return 2;
    }
    var pending: std.ArrayList(Pending) = .empty;
    for (entries, graph.entries) |path, id| try pending.append(arena, .{ .path = path, .id = id });
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var nodes: std.ArrayList(Node) = .empty;
    while (pending.pop()) |next| {
        if ((try seen.getOrPut(arena, next.path)).found_existing) continue;
        const file = loaded.files[next.id];
        var edges: std.ArrayList(Edge) = .empty;
        const program = loaded.parsed[next.id].program orelse continue;
        var i: usize = 0;
        for (program.stmts) |stmt| {
            if (stmt.kind != .use) continue;
            defer i += 1;
            const name = try std.mem.join(arena, ".", stmt.kind.use.segments);
            switch (file.imports[i]) {
                .standard => try edges.append(arena, .{ .name = name, .resolution = .standard }),
                .module => |id| if (loaded.files[id].library) |library| {
                    try edges.append(arena, .{ .name = name, .resolution = .library, .library = @tagName(library) });
                } else {
                    const found = file.graph_edges[i].found orelse return graphError(err, "resolved import has no source path\n", .{});
                    const path = loader.graphRelative(root, found) orelse return graphError(err, "module is outside the module root: `{s}`\n", .{found});
                    try edges.append(arena, .{ .name = name, .resolution = .file, .path = path });
                    try pending.append(arena, .{ .path = path, .id = id });
                },
                else => unreachable,
            }
        }
        try nodes.append(arena, .{ .path = next.path, .imports = edges.items });
    }
    std.sort.pdq(Node, nodes.items, {}, nodeLess);
    try std.json.Stringify.value(.{
        .schema_version = @as(u32, 1),
        .runtime_revision = @import("zxsh_options").source_revision,
        .entries = entries,
        .modules = nodes.items,
    }, .{}, out);
    try out.writeByte('\n');
    return 0;
}

pub fn run(arena: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, err: *std.Io.Writer, args: []const [:0]const u8) !u8 {
    var roots: std.ArrayList([]const u8) = .empty;
    var entries: std.ArrayList([]const u8) = .empty;
    var format: []const u8 = "json";
    var positional = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const word = args[i];
        if (std.mem.eql(u8, word, "--help") or std.mem.eql(u8, word, "-h")) {
            try out.writeAll(help);
            return 0;
        }
        if (std.mem.eql(u8, word, "--")) {
            positional = positional or i + 1 < args.len;
            break;
        }
        const eq = std.mem.indexOfScalar(u8, word, '=');
        const option = if (eq) |p| word[0..p] else word;
        const long = std.mem.eql(u8, option, "--root") or std.mem.eql(u8, option, "--entry") or std.mem.eql(u8, option, "--format");
        if (!long) {
            if (std.mem.startsWith(u8, option, "-")) return argError(err, "unknown `xsht module-graph` option '{s}'", .{word});
            positional = true;
            continue;
        }
        const value = if (eq) |p| word[p + 1 ..] else value: {
            i += 1;
            if (i == args.len or std.mem.startsWith(u8, args[i], "--")) return argError(err, "`xsht module-graph {s}` requires {s}", .{ option, if (std.mem.eql(u8, option, "--root")) "DIR" else if (std.mem.eql(u8, option, "--entry")) "MODULE" else "FORMAT" });
            break :value args[i];
        };
        if (std.mem.eql(u8, option, "--root")) try roots.append(arena, value) else if (std.mem.eql(u8, option, "--entry")) try entries.append(arena, value) else format = value;
    }
    if (positional) return argError(err, "`xsht module-graph` takes its modules from `--entry MODULE`", .{});
    if (!std.mem.eql(u8, format, "json")) return argError(err, "`xsht module-graph --format` accepts json", .{});
    if (roots.items.len != 1) return argError(err, "`xsht module-graph` requires one `--root DIR`", .{});
    if (entries.items.len == 0) return argError(err, "`xsht module-graph` requires at least one `--entry MODULE`", .{});
    for (entries.items, 0..) |entry, n| {
        for (entries.items[0..n]) |previous| if (std.mem.eql(u8, previous, entry)) return argError(err, "`xsht module-graph --entry {s}` is given twice", .{entry});
        if (!plainPath(entry)) return graphError(err, "entry `{s}` is not a plain slash path below the module root\n", .{entry});
    }
    const operand = roots.items[0];
    const root = std.Io.Dir.cwd().realPathFileAlloc(io, operand, arena) catch |failure| return graphError(err, "cannot read module root `{s}`: {s}\n", .{ operand, loader.readError(failure) });
    const stat = std.Io.Dir.cwd().statFile(io, root, .{}) catch |failure| return graphError(err, "cannot read module root `{s}`: {s}\n", .{ operand, loader.readError(failure) });
    if (stat.kind != .directory) return graphError(err, "module root `{s}` is not a directory\n", .{operand});
    const graph = try loader.loadRootGraph(arena, io, root, entries.items);
    return switch (graph) {
        .failure => |message| graphError(err, "{s}", .{message}),
        .graph => |ready| emit(arena, out, err, root, entries.items, ready),
    };
}

test "plain slash entries" {
    for ([_][]const u8{ "main.xsh", "mcp/client.xsh" }) |path| try std.testing.expect(plainPath(path));
    for ([_][]const u8{ "", "/main.xsh", "./main.xsh", "../main.xsh", "a/../main.xsh", "a//main.xsh", "a/./main.xsh", "a/" }) |path| try std.testing.expect(!plainPath(path));
}
