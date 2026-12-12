const std = @import("std");
const Walk = @import("Walk.zig");
const Decl = @import("Decl.zig");
const testing = std.testing;

/// The walk keeps every allocation for the life of a run, so a test gives it
/// an arena of its own and lets one `deinit` do the teardown.
const Fixture = struct {
    arena: std.heap.ArenaAllocator,

    fn init() Fixture {
        return .{ .arena = .init(testing.allocator) };
    }

    fn deinit(self: *Fixture) void {
        self.arena.deinit();
        self.* = undefined;
    }

    fn allocator(self: *Fixture) std.mem.Allocator {
        return self.arena.allocator();
    }
};

fn setupTest(allocator: std.mem.Allocator) !void {
    Walk.files = .empty;
    Walk.decls = .empty;
    Walk.modules = .empty;
    Walk.init(allocator, testing.io);
    Decl.init(allocator);
}

fn addTestFile(allocator: std.mem.Allocator, name: []const u8, source: []const u8) !Walk.File.Index {
    const owned = try allocator.dupeSentinel(u8, source, 0);
    return Walk.addFile(name, owned);
}

test "simple public member resolution" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source = "pub const A = 1;\n";
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.A");
    try testing.expect(decl != null);
    try testing.expectEqualStrings("A", decl.?.extraInfo().name);
}

test "nested struct member resolution" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source =
        \\pub const S = struct {
        \\    pub const Foo = 123;
        \\};
        \\
    ;
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.S.Foo");
    try testing.expect(decl != null);
    try testing.expectEqualStrings("Foo", decl.?.extraInfo().name);
}

test "alias chain resolution" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source =
        \\pub const A = struct {
        \\    pub const B = 1;
        \\};
        \\pub const X = A;
        \\
    ;
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.X.B");
    try testing.expect(decl != null);
    try testing.expectEqualStrings("B", decl.?.extraInfo().name);
}

test "private member not resolved" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source = "const hidden = 1;\n";
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.hidden");
    try testing.expect(decl == null);
}

test "non-existent symbol" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source = "pub const A = 1;\n";
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.DoesNotExist");
    try testing.expect(decl == null);
}

test "categorize struct with fields as container" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source =
        \\pub const S = struct {
        \\    x: i32,
        \\};
        \\
    ;
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.S");
    try testing.expect(decl != null);
    const category = decl.?.categorize();
    try testing.expect(category == .container);
}

test "categorize struct with only consts as namespace" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source =
        \\pub const S = struct {
        \\    pub const A = 1;
        \\};
        \\
    ;
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.S");
    try testing.expect(decl != null);
    const category = decl.?.categorize();
    try testing.expect(category == .namespace);
}

test "type function categorization" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source =
        \\pub fn MyType() type {
        \\    return struct {};
        \\}
        \\
    ;
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.MyType");
    try testing.expect(decl != null);
    const category = decl.?.categorize();
    try testing.expect(category == .type_function);
}

test "regular function categorization" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source =
        \\pub fn myFunc() i32 {
        \\    return 1;
        \\}
        \\
    ;
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.myFunc");
    try testing.expect(decl != null);
    const category = decl.?.categorize();
    try testing.expect(category == .function);
}

test "deep alias chain within limit" {
    var fixture: Fixture = .init();
    defer fixture.deinit();
    const allocator = fixture.allocator();
    try setupTest(allocator);

    const source =
        \\pub const A = struct { pub const X = 1; };
        \\pub const B = A;
        \\pub const C = B;
        \\pub const D = C;
        \\pub const E = D;
        \\
    ;
    const file_idx = try addTestFile(allocator, "mod.zig", source);
    try Walk.modules.put(allocator, "mod", file_idx);

    const decl = try Walk.resolveHierarchical(allocator, "mod.E.X");
    try testing.expect(decl != null);
    try testing.expectEqualStrings("X", decl.?.extraInfo().name);
}
