//! passlib 1.7.4's known-answer table from the pinned donor snapshot, run
//! against the four schemes BPOZ-45 ports.

const std = @import("std");
const digest = @import("digest");
const testing = std.testing;

const Kind = enum { correct, disabled, config, malformed, unidentified, own, foreign };

const Vector = struct {
    scheme: []const u8,
    kind: Kind,
    hash: []const u8,
    password: ?[]const u8 = null,
    wrong: ?[]const u8 = null,
    user: ?[]const u8 = null,
    realm: ?[]const u8 = null,
};

const crypt = digest.crypt;
const Scheme = enum { md5_crypt, sha256_crypt, sha512_crypt, des_crypt };

fn schemeNamed(name: []const u8) ?Scheme {
    if (std.mem.eql(u8, name, "md5_crypt")) return .md5_crypt;
    if (std.mem.eql(u8, name, "sha256_crypt")) return .sha256_crypt;
    if (std.mem.eql(u8, name, "sha512_crypt")) return .sha512_crypt;
    if (std.mem.eql(u8, name, "des_crypt")) return .des_crypt;
    return null;
}

fn identify(scheme: Scheme, hash: []const u8) bool {
    return switch (scheme) {
        .md5_crypt => crypt.md5_crypt.identify(hash),
        .sha256_crypt => crypt.sha256_crypt.identify(hash),
        .sha512_crypt => crypt.sha512_crypt.identify(hash),
        .des_crypt => crypt.des_crypt.identify(hash),
    };
}

fn verify(scheme: Scheme, ctx: crypt.Context, password: []const u8, hash: []const u8) crypt.Error!bool {
    return switch (scheme) {
        .md5_crypt => crypt.md5_crypt.verify(ctx, password, hash),
        .sha256_crypt => crypt.sha256_crypt.verify(ctx, password, hash),
        .sha512_crypt => crypt.sha512_crypt.verify(ctx, password, hash),
        .des_crypt => crypt.des_crypt.verify(ctx, password, hash),
    };
}

const Tally = struct {
    ran: usize = 0,
    failed: usize = 0,

    fn fail(t: *Tally, vector: Vector, comptime fmt: []const u8, args: anytype) void {
        t.failed += 1;
        std.debug.print("{s} {s} {s}: " ++ fmt ++ "\n", .{ vector.scheme, @tagName(vector.kind), vector.hash } ++ args);
    }
};

fn run(t: *Tally, vector: Vector) void {
    const scheme = schemeNamed(vector.scheme) orelse return;
    t.ran += 1;
    const ctx: crypt.Context = .{ .io = testing.io, .gpa = testing.allocator, .user = vector.user, .realm = vector.realm };
    const identified = identify(scheme, vector.hash);
    switch (vector.kind) {
        .correct, .disabled => {
            if (!identified) return t.fail(vector, "not identified", .{});
            const want = vector.kind == .correct;
            const got = verify(scheme, ctx, vector.password.?, vector.hash) catch |err| return t.fail(vector, "verify: {s}", .{@errorName(err)});
            if (got != want) return t.fail(vector, "verify returned {}", .{got});
            if (vector.wrong) |wrong| {
                const bad = verify(scheme, ctx, wrong, vector.hash) catch |err| return t.fail(vector, "wrong password verify: {s}", .{@errorName(err)});
                if (bad) return t.fail(vector, "the wrong password {s} verified", .{wrong});
            }
        },
        .config, .malformed => {
            if (!identified) return t.fail(vector, "not identified", .{});
            expectMalformed(t, vector, scheme, ctx);
        },
        .unidentified, .foreign => {
            if (identified) return t.fail(vector, "identified", .{});
            expectMalformed(t, vector, scheme, ctx);
        },
        .own => {
            if (!identified) return t.fail(vector, "not identified", .{});
            _ = verify(scheme, ctx, "stub", vector.hash) catch {};
        },
    }
}

fn expectMalformed(t: *Tally, vector: Vector, scheme: Scheme, ctx: crypt.Context) void {
    if (verify(scheme, ctx, "stub", vector.hash)) |_| {
        t.fail(vector, "verify did not reject the hash", .{});
    } else |err| {
        if (err != error.MalformedHash) t.fail(vector, "verify: {s} rather than MalformedHash", .{@errorName(err)});
    }
}

test "passlib's known-answer tables for the ported schemes" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const source = try alloc.dupeSentinel(u8, digest.known_vectors, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    const vectors = try std.zon.parse.fromSlice([]const Vector, .{
        .gpa = alloc,
        .arena = alloc,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    });

    var tally: Tally = .{};
    for (vectors) |vector| run(&tally, vector);
    try testing.expect(tally.ran > 0);
    try testing.expectEqual(@as(usize, 0), tally.failed);
}
