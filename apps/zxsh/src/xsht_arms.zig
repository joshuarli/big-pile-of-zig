//! `lint.identical-match-arms`: neighbouring arms of a `match` with the same
//! body and no guard, which one arm with several patterns can replace.
const std = @import("std");
const syntax = @import("xsht_syntax.zig");
const Span = syntax.Span;

pub const Merge = struct { span: Span, replacement: []const u8 };

/// The arms of `source` that can be one, if the changed text still checks. A
/// text that the reader refuses has none.
pub fn mergeable(arena: std.mem.Allocator, source: []const u8) error{OutOfMemory}![]const Merge {
    const tree = syntax.parse(arena, source) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unsupported => return &.{},
    };
    var search: Search = .{ .arena = arena, .source = source };
    try search.children(tree.statements);
    return search.found.items;
}

const Search = struct {
    arena: std.mem.Allocator,
    source: []const u8,
    found: std.ArrayList(Merge) = .empty,

    fn children(self: *Search, value: anytype) error{OutOfMemory}!void {
        const T = @TypeOf(value);
        if (T == []const syntax.ValueArm or T == []const syntax.Arm) try self.arms(value);
        switch (@typeInfo(T)) {
            .pointer => |pointer| if (pointer.size == .slice) {
                if (pointer.child != u8) for (value) |item| try self.children(item);
            } else if (pointer.child != syntax.StageInfo) try self.children(value.*),
            .optional => if (value) |inner| try self.children(inner),
            .@"struct" => |info| inline for (info.field_names) |name| try self.children(@field(value, name)),
            .@"union" => switch (value) {
                inline else => |payload| try self.children(payload),
            },
            else => {},
        }
    }

    fn arms(self: *Search, items: anytype) error{OutOfMemory}!void {
        var start: usize = 0;
        while (start + 1 < items.len) {
            const first = items[start];
            if (first.guard != null) {
                start += 1;
                continue;
            }
            var end = start + 1;
            while (end < items.len and items[end].guard == null and self.equal(body(first), body(items[end]))) end += 1;
            defer start = end;
            if (end == start + 1) continue;
            const text = std.mem.trimEnd(u8, body(first).span.slice(self.source), " \t\r\n");
            const last = std.mem.trimEnd(u8, self.source[0..body(items[end - 1]).span.end], " \t\r\n").len;
            const span: Span = .{ .start = first.pattern.span.start, .end = @intCast(last) };
            if (std.mem.indexOfScalar(u8, span.slice(self.source), '#') != null) continue;
            var written: std.ArrayList(u8) = .empty;
            for (items[start..end], 0..) |arm, index| {
                if (index != 0) try written.appendSlice(self.arena, " | ");
                try written.appendSlice(self.arena, arm.pattern.span.slice(self.source));
            }
            try written.appendSlice(self.arena, " => ");
            try written.appendSlice(self.arena, text);
            try self.found.append(self.arena, .{ .span = span, .replacement = written.items });
        }
    }

    fn body(arm: anytype) if (@TypeOf(arm) == syntax.Arm) *const syntax.Block else *const syntax.Expr {
        return if (@TypeOf(arm) == syntax.Arm) arm.block else arm.value;
    }

    /// Whether two trees are the same but for where they stand.
    fn equal(self: *const Search, a: anytype, b: @TypeOf(a)) bool {
        const T = @TypeOf(a);
        if (T == *syntax.Expr or T == *const syntax.Expr) switch (a.kind) {
            // Their values are only in the text.
            .str, .path_str, .glob_str, .bytes => return std.meta.activeTag(a.kind) == std.meta.activeTag(b.kind) and
                std.mem.eql(u8, a.span.slice(self.source), b.span.slice(self.source)),
            else => {},
        };
        if (T == Span) return true;
        switch (@typeInfo(T)) {
            .pointer => |pointer| {
                if (pointer.size != .slice) return a == b or self.equal(a.*, b.*);
                if (pointer.child == u8) return std.mem.eql(u8, a, b);
                if (a.len != b.len) return false;
                for (a, b) |x, y| if (!self.equal(x, y)) return false;
                return true;
            },
            .optional => {
                if (a == null or b == null) return a == null and b == null;
                return self.equal(a.?, b.?);
            },
            .@"struct" => |info| {
                inline for (info.field_names) |name| if (!self.equal(@field(a, name), @field(b, name))) return false;
                return true;
            },
            .@"union" => {
                if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
                switch (a) {
                    inline else => |payload, tag| return self.equal(payload, @field(b, @tagName(tag))),
                }
            },
            .void => return true,
            else => return a == b,
        }
    }
};
