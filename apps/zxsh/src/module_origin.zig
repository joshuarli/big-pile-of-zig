//! First-acquisition module spelling evidence. It is not an inode authority,
//! a path lookup, or a cross-evaluator type ID.
const std = @import("std");

pub const Kind = enum(u8) {
    synthetic = 0,
    realpath_observed = 1,
    lexical_fallback = 2,
    descriptor = 3,
    builtin = 4,
};

pub const Row = struct {
    kind: Kind,
    path: []const u8,

    pub fn eql(a: Row, b: Row) bool {
        return a.kind == b.kind and std.mem.eql(u8, a.path, b.path);
    }

    pub fn valid(self: Row) bool {
        if (std.mem.indexOfScalar(u8, self.path, 0) != null) return false;
        return switch (self.kind) {
            .synthetic => true,
            .builtin => std.mem.endsWith(u8, self.path, ">") and
                (std.mem.startsWith(u8, self.path, "<stdlib/") or std.mem.startsWith(u8, self.path, "<xsh-library:")),
            .realpath_observed, .lexical_fallback, .descriptor => absoluteNormalized(self.path),
        };
    }

    /// Only this ordinary loader observation is admitted for comparison-only
    /// nominal signatures. A descriptor tag is not ordinary path authority.
    /// The basename is presentation only; comparison uses the whole path.
    pub fn qualifier(self: Row) ?[]const u8 {
        if (self.kind != .realpath_observed or !self.valid()) return null;
        const name = self.path[(std.mem.lastIndexOfScalar(u8, self.path, '/') orelse return null) + 1 ..];
        if (!std.mem.endsWith(u8, name, ".xsh")) return null;
        const stem = name[0 .. name.len - ".xsh".len];
        if (stem.len == 0 or !(std.ascii.isAlphabetic(stem[0]) or stem[0] == '_')) return null;
        for (stem[1..]) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return null;
        return stem;
    }
};

fn absoluteNormalized(path: []const u8) bool {
    if (path.len == 0 or path[0] != '/') return false;
    if (path.len == 1) return true;
    var components = std.mem.splitScalar(u8, path[1..], '/');
    while (components.next()) |component| {
        if (component.len == 0 or std.mem.eql(u8, component, ".") or std.mem.eql(u8, component, "..")) return false;
    }
    return true;
}

test "comparison origin qualification requires an ordinary canonical path observation" {
    const t = std.testing;
    const valid: Row = .{ .kind = .realpath_observed, .path = "/tmp/actual.xsh" };
    try t.expectEqualStrings("actual", valid.qualifier().?);
    for ([_]Kind{ .lexical_fallback, .descriptor, .synthetic, .builtin }) |kind| {
        const changed: Row = .{ .kind = kind, .path = valid.path };
        try t.expect(changed.qualifier() == null);
    }
    for ([_][]const u8{ "", "relative.xsh", "/a//b.xsh", "/a/./b.xsh", "/a/../b.xsh", "/a.xsh/", "/a\x00.xsh" }) |path| {
        const bad: Row = .{ .kind = .realpath_observed, .path = path };
        try t.expect(!bad.valid() and bad.qualifier() == null);
    }
    // These paths can be ordinary canonical observations, but the
    // comparison-only diagnostic slice has no proven written qualifier.
    for ([_][]const u8{ "/", "/not-a-simple-name.xsh", "/name.txt" }) |path| {
        const held: Row = .{ .kind = .realpath_observed, .path = path };
        try t.expect(held.valid() and held.qualifier() == null);
    }
}
