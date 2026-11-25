const std = @import("std");
const catalog = @import("catalog.zig");
const graph = @import("graph_data.zig");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    defer args.deinit();
    _ = args.skip();
    const filter: ?[]const u8 = args.next();

    const stdout = std.Io.File.stdout();
    try stdout.writeStreamingAll(init.io, "package\ttier\tmodule\tdependencies\n");
    for (catalog.packages) |pkg| {
        if (filter) |only| {
            if (!std.mem.eql(u8, only, pkg.name)) continue;
        }
        var buf: [8192]u8 = undefined;
        const line = try std.fmt.bufPrint(&buf, "{s}\t{s}\t{s}\t{s}\n", .{
            pkg.name,
            @tagName(pkg.tier),
            pkg.module orelse "-",
            edgesFor(pkg.name),
        });
        try stdout.writeStreamingAll(init.io, line);
    }
}

fn edgesFor(name: []const u8) []const u8 {
    for (graph.edges) |edge| {
        if (std.mem.eql(u8, edge.name, name)) return renderEdges(edge);
    }
    return "-";
}

var joined_buf: [4096]u8 = undefined;

fn renderEdges(edge: graph.Edge) []const u8 {
    const total = edge.deps.len + edge.optional_deps.len;
    var n: usize = 0;
    for (0..total) |i| {
        const optional = i >= edge.deps.len;
        const dep = if (optional) edge.optional_deps[i - edge.deps.len] else edge.deps[i];
        if (i != 0) {
            if (n == joined_buf.len) return "";
            joined_buf[n] = ',';
            n += 1;
        }
        if (n + dep.len + @intFromBool(optional) > joined_buf.len) return "";
        @memcpy(joined_buf[n .. n + dep.len], dep);
        n += dep.len;
        if (optional) {
            joined_buf[n] = '?';
            n += 1;
        }
    }
    return joined_buf[0..n];
}
