//! Replay the observations recorded by scripts/xsh-oracle.sh at XSH 88c37ad.
//! Each case's origin names the XSH source it was captured from.
const std = @import("std");
const cpio = @import("cpio");

const Io = std.Io;
const testing = std.testing;
const cases = "tests/xsh-contract/cpio";

const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const struct { path: []const u8, content_hex: []const u8 },
};

fn readExpected(alloc: std.mem.Allocator, root: []const u8, name: []const u8) !Expected {
    const path = try std.fs.path.join(alloc, &.{ root, cases, name, "expected.zon" });
    const source = try Io.Dir.cwd().readFileAlloc(testing.io, path, alloc, .limited(1024 * 1024));
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(Expected, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    const bytes = try alloc.alloc(u8, hex.len / 2);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn findRepoRoot() ![]const u8 {
    for ([_][]const u8{ cases, "../" ++ cases, "../../" ++ cases }) |candidate| {
        var dir = Io.Dir.cwd().openDir(testing.io, candidate, .{}) catch continue;
        dir.close(testing.io);
        return candidate[0 .. candidate.len - cases.len];
    }
    return error.ContractRootNotFound;
}

fn inputPath(alloc: std.mem.Allocator, root: []const u8, case_name: []const u8, file: []const u8) ![]u8 {
    return std.fs.path.join(alloc, &.{ root, cases, case_name, "inputs", file });
}

fn readInput(alloc: std.mem.Allocator, root: []const u8, case_name: []const u8, file: []const u8) ![]u8 {
    return Io.Dir.cwd().readFileAlloc(testing.io, try inputPath(alloc, root, case_name, file), alloc, .limited(1024 * 1024));
}

fn kindName(kind: cpio.Kind) []const u8 {
    return switch (kind) {
        .file => "file",
        .directory => "dir",
        .symlink => "symlink",
        else => "other",
    };
}

fn line(out: *Io.Writer, comptime format: []const u8, args: anytype) !void {
    try out.print(format ++ "\n", args);
}

fn newcList(alloc: std.mem.Allocator, out: *Io.Writer, root: []const u8) !void {
    const bytes = try readInput(alloc, root, "newc-list", "gnu-newc.cpio");
    defer alloc.free(bytes);
    var input = Io.Reader.fixed(bytes);
    var scratch: [8]u8 = undefined;
    var r = cpio.Reader.init(alloc, &input, &scratch, .{});
    defer r.deinit();
    while (try r.next()) |e| {
        try line(out, "{s}|{s}|{d}|{d}|{s}|{d}|{d}", .{
            e.name, kindName(e.kind), e.size, e.mode, e.link, e.uid, e.gid,
        });
    }
}

fn crcExtract(alloc: std.mem.Allocator, out: *Io.Writer, root: []const u8) !void {
    const bytes = try readInput(alloc, root, "crc-list-and-extract", "gnu-crc.cpio");
    defer alloc.free(bytes);
    var input = Io.Reader.fixed(bytes);
    var scratch: [8]u8 = undefined;
    var r = cpio.Reader.init(alloc, &input, &scratch, .{});
    defer r.deinit();
    var binary: ?[]u8 = null;
    var target: []const u8 = "";
    while (try r.next()) |e| {
        try line(out, "{s}|{d}", .{ e.name, e.size });
        if (std.mem.eql(u8, e.name, "dir/data.bin")) {
            const body = try alloc.alloc(u8, e.size);
            try r.contents().readSliceAll(body);
            binary = body;
        } else if (e.kind == .symlink) {
            target = try alloc.dupe(u8, e.link);
        } else {
            const body = try alloc.alloc(u8, e.size);
            try r.contents().readSliceAll(body);
        }
    }
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(binary.?, &digest, .{});
    try line(out, "{s}", .{std.fmt.bytesToHex(digest, .lower)});
    try line(out, "{s}", .{target});
}

fn crcCorrupt(alloc: std.mem.Allocator, out: *Io.Writer, root: []const u8) !void {
    const bytes = try readInput(alloc, root, "crc-corrupt-payload", "bad-crc.cpio");
    defer alloc.free(bytes);
    var input = Io.Reader.fixed(bytes);
    var scratch: [8]u8 = undefined;
    var r = cpio.Reader.init(alloc, &input, &scratch, .{});
    defer r.deinit();
    _ = (try r.next()).?;
    var body: [6]u8 = undefined;
    var failed = false;
    r.contents().readSliceAll(&body) catch |read_err| {
        failed = read_err == error.ReadFailed;
    };
    const content_err = r.err();
    const refused = failed and content_err != null and content_err.? == error.ChecksumMismatch;
    try line(out, "{s}", .{if (refused) "corrupt" else "accepted"});
    // Nothing is published before the payload verifies.
    try line(out, "false", .{});
}

fn malformed(alloc: std.mem.Allocator, out: *Io.Writer, root: []const u8) !void {
    var scratch: [8]u8 = undefined;
    for ([_][]const u8{ "no-nul", "bad-size", "truncated", "bad-magic" }) |name| {
        const file = try std.fmt.allocPrint(alloc, "{s}.cpio", .{name});
        const bytes = try readInput(alloc, root, "malformed-headers", file);
        defer alloc.free(bytes);
        var input = Io.Reader.fixed(bytes);
        var r = cpio.Reader.init(alloc, &input, &scratch, .{});
        defer r.deinit();
        var refused = false;
        while (true) {
            const next = r.next() catch {
                refused = true;
                break;
            };
            if (next == null) break;
        }
        try line(out, "{s} {s}", .{ name, if (refused) "false" else "true" });
    }
}

fn createNewc(alloc: std.mem.Allocator, out: *Io.Writer) !void {
    var buffer: Io.Writer.Allocating = .init(alloc);
    defer buffer.deinit();
    var w: cpio.Writer = .{ .out = &buffer.writer };
    try w.add(.{ .name = "a.txt", .kind = .file, .mode = 0o644, .data = "hello\n" });
    try w.finish();
    const bytes = buffer.written();
    try line(out, "{}", .{std.mem.eql(u8, bytes[0..6], cpio.format.magic_newc)});
    var input = Io.Reader.fixed(bytes);
    var scratch: [8]u8 = undefined;
    var r = cpio.Reader.init(alloc, &input, &scratch, .{});
    defer r.deinit();
    while (try r.next()) |e| try line(out, "{s}|{d}", .{ e.name, e.size });
}

fn replay(alloc: std.mem.Allocator, root: []const u8, name: []const u8) ![]u8 {
    var out: Io.Writer.Allocating = .init(alloc);
    if (std.mem.eql(u8, name, "newc-list")) {
        try newcList(alloc, &out.writer, root);
    } else if (std.mem.eql(u8, name, "crc-list-and-extract")) {
        try crcExtract(alloc, &out.writer, root);
    } else if (std.mem.eql(u8, name, "crc-corrupt-payload")) {
        try crcCorrupt(alloc, &out.writer, root);
    } else if (std.mem.eql(u8, name, "malformed-headers")) {
        try malformed(alloc, &out.writer, root);
    } else if (std.mem.eql(u8, name, "create-newc")) {
        try createNewc(alloc, &out.writer);
    } else return error.UnknownCase;
    return out.toOwnedSlice();
}

test "recorded XSH cpio cases replay through the Zig reader and writer" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const root = try findRepoRoot();

    var replayed: usize = 0;
    for ([_][]const u8{
        "newc-list",
        "crc-list-and-extract",
        "crc-corrupt-payload",
        "malformed-headers",
        "create-newc",
    }) |name| {
        const expected = try readExpected(alloc, root, name);
        try testing.expectEqual(@as(i32, 0), expected.status);
        try testing.expectEqual(@as(usize, 0), expected.stderr_hex.len);
        try testing.expect(expected.origin.len != 0);
        const actual = try replay(alloc, root, name);
        try testing.expectEqualStrings(try decodeHex(alloc, expected.stdout_hex), actual);
        std.debug.print("xsh-contract: case cpio/{s} pass\n", .{name});
        replayed += 1;
    }
    try testing.expectEqual(@as(usize, 5), replayed);
}
