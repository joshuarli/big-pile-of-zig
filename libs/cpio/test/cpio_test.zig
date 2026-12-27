const std = @import("std");
const cpio = @import("cpio");

const Io = std.Io;
const testing = std.testing;

fn fixture(alloc: std.mem.Allocator, path: []const u8) ![]u8 {
    return Io.Dir.cwd().readFileAlloc(testing.io, path, alloc, .limited(1024 * 1024));
}

test "the GNU-shaped newc fixture lists every member with its metadata" {
    const bytes = try fixture(testing.allocator, "tests/xsh-contract/cpio/newc-list/inputs/gnu-newc.cpio");
    defer testing.allocator.free(bytes);
    var input = Io.Reader.fixed(bytes);
    var scratch: [8]u8 = undefined;
    var r = cpio.Reader.init(testing.allocator, &input, &scratch, .{});
    defer r.deinit();

    const want = [_]struct { name: []const u8, kind: cpio.Kind, size: u32, mode: u32, link: []const u8 }{
        .{ .name = "dir", .kind = .directory, .size = 0, .mode = 0o755, .link = "" },
        .{ .name = "dir/data.bin", .kind = .file, .size = 11, .mode = 0o600, .link = "" },
        .{ .name = "a.txt", .kind = .file, .size = 6, .mode = 0o644, .link = "" },
        .{ .name = "sym", .kind = .symlink, .size = 5, .mode = 0o777, .link = "a.txt" },
        .{ .name = "sp ace.txt", .kind = .file, .size = 7, .mode = 0o640, .link = "" },
        .{ .name = "empty.txt", .kind = .file, .size = 0, .mode = 0o644, .link = "" },
    };
    for (want) |w| {
        const e = (try r.next()).?;
        try testing.expectEqualStrings(w.name, e.name);
        try testing.expectEqual(w.kind, e.kind);
        try testing.expectEqual(w.size, e.size);
        try testing.expectEqual(w.mode, e.mode);
        try testing.expectEqualStrings(w.link, e.link);
        try testing.expectEqual(@as(u32, 1000), e.uid);
        try testing.expectEqual(@as(u32, 1000), e.gid);
        if (e.kind == .file and e.size != 0) {
            const body = try testing.allocator.alloc(u8, e.size);
            defer testing.allocator.free(body);
            try r.contents().readSliceAll(body);
        }
    }
    try testing.expectEqual(@as(?cpio.Entry, null), try r.next());
}

test "CRC-newc payloads verify from a stream that delivers three bytes at a time" {
    const bytes = try fixture(testing.allocator, "tests/xsh-contract/cpio/crc-list-and-extract/inputs/gnu-crc.cpio");
    defer testing.allocator.free(bytes);
    var input: Tiny = undefined;
    Tiny.init(&input, bytes);
    var scratch: [2]u8 = undefined;
    var r = cpio.Reader.init(testing.allocator, &input.interface, &scratch, .{});
    defer r.deinit();

    var payload: ?[]u8 = null;
    defer if (payload) |p| testing.allocator.free(p);
    while (try r.next()) |e| {
        try testing.expectEqual(cpio.Format.crc_newc, e.format);
        if (std.mem.eql(u8, e.name, "sym")) {
            try testing.expectEqualStrings("a.txt", e.link);
        } else if (std.mem.eql(u8, e.name, "dir/data.bin")) {
            const body = try testing.allocator.alloc(u8, e.size);
            try r.contents().readSliceAll(body);
            payload = body;
        } else {
            const body = try testing.allocator.alloc(u8, e.size);
            defer testing.allocator.free(body);
            try r.contents().readSliceAll(body);
        }
    }
    try testing.expectEqual(@as(?cpio.ContentError, null), r.err());
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(payload.?, &digest, .{});
    try testing.expectEqualStrings(
        "41b9a290f7aaab1d86c4a146ed5182e766e089aa645ae91f4d3f393e5e86ee29",
        &std.fmt.bytesToHex(digest, .lower),
    );
}

test "a CRC-newc payload mismatch is an error whether read or skipped" {
    const bytes = try fixture(testing.allocator, "tests/xsh-contract/cpio/crc-corrupt-payload/inputs/bad-crc.cpio");
    defer testing.allocator.free(bytes);

    var input = Io.Reader.fixed(bytes);
    var scratch: [8]u8 = undefined;
    var r = cpio.Reader.init(testing.allocator, &input, &scratch, .{});
    defer r.deinit();
    const e = (try r.next()).?;
    try testing.expectEqualStrings("a.txt", e.name);
    var body: [6]u8 = undefined;
    try testing.expectError(error.ReadFailed, r.contents().readSliceAll(&body));
    try testing.expectEqual(@as(?cpio.ContentError, error.ChecksumMismatch), r.err());

    var skipped = Io.Reader.fixed(bytes);
    var r2 = cpio.Reader.init(testing.allocator, &skipped, &scratch, .{});
    defer r2.deinit();
    _ = (try r2.next()).?;
    try testing.expectError(error.ChecksumMismatch, r2.next());
}

test "malformed and truncated headers fail with errors, never panics" {
    var scratch: [8]u8 = undefined;
    const cases = [_]struct { file: []const u8, want: anyerror }{
        .{ .file = "tests/xsh-contract/cpio/malformed-headers/inputs/no-nul.cpio", .want = error.InvalidHeader },
        .{ .file = "tests/xsh-contract/cpio/malformed-headers/inputs/bad-size.cpio", .want = error.InvalidHeader },
        .{ .file = "tests/xsh-contract/cpio/malformed-headers/inputs/truncated.cpio", .want = error.Truncated },
        .{ .file = "tests/xsh-contract/cpio/malformed-headers/inputs/bad-magic.cpio", .want = error.UnsupportedFormat },
    };
    for (cases) |case| {
        const bytes = try fixture(testing.allocator, case.file);
        defer testing.allocator.free(bytes);
        var input = Io.Reader.fixed(bytes);
        var r = cpio.Reader.init(testing.allocator, &input, &scratch, .{});
        defer r.deinit();
        try testing.expectError(case.want, r.next());
    }
}

test "dirty bytes after the trailer are refused" {
    const original = try fixture(testing.allocator, "tests/xsh-contract/cpio/newc-list/inputs/gnu-newc.cpio");
    defer testing.allocator.free(original);
    const bytes = try testing.allocator.alloc(u8, original.len + 1);
    defer testing.allocator.free(bytes);
    @memcpy(bytes[0..original.len], original);
    bytes[original.len] = 0xff;
    var input = Io.Reader.fixed(bytes);
    var scratch: [8]u8 = undefined;
    var r = cpio.Reader.init(testing.allocator, &input, &scratch, .{});
    defer r.deinit();
    for (0..6) |_| _ = (try r.next()).?;
    try testing.expectError(error.InvalidTrailer, r.next());
}

test "a writer's newc archive carries the metadata the reader returns" {
    var buffer: Io.Writer.Allocating = .init(testing.allocator);
    defer buffer.deinit();
    var w: cpio.Writer = .{ .out = &buffer.writer };
    try w.add(.{
        .name = "dev/null",
        .kind = .character_device,
        .mode = 0o666,
        .uid = 12,
        .gid = 34,
        .mtime = 0x3A7B8372,
        .device = .{ .major = 1, .minor = 3 },
    });
    try w.add(.{ .name = "note", .kind = .file, .mode = 0o640, .data = "abc" });
    try w.finish();

    var input = Io.Reader.fixed(buffer.written());
    var scratch: [4]u8 = undefined;
    var r = cpio.Reader.init(testing.allocator, &input, &scratch, .{});
    defer r.deinit();
    const dev = (try r.next()).?;
    try testing.expectEqual(cpio.Kind.character_device, dev.kind);
    try testing.expectEqual(cpio.Device{ .major = 1, .minor = 3 }, dev.device);
    try testing.expectEqual(@as(u32, 12), dev.uid);
    try testing.expectEqual(@as(u32, 34), dev.gid);
    const note = (try r.next()).?;
    try testing.expectEqual(@as(u32, 3), note.size);
    var body: [3]u8 = undefined;
    try r.contents().readSliceAll(&body);
    try testing.expectEqualStrings("abc", &body);
    try testing.expectEqual(@as(?cpio.Entry, null), try r.next());
}

test "an allocation failure while reading a name is an OutOfMemory error" {
    const bytes = try fixture(testing.allocator, "tests/xsh-contract/cpio/newc-list/inputs/gnu-newc.cpio");
    defer testing.allocator.free(bytes);
    var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    var input = Io.Reader.fixed(bytes);
    var scratch: [8]u8 = undefined;
    var r = cpio.Reader.init(failing.allocator(), &input, &scratch, .{});
    defer r.deinit();
    try testing.expectError(error.OutOfMemory, r.next());
}

test "a failed input read is reported instead of panicking" {
    const bytes = try fixture(testing.allocator, "tests/xsh-contract/cpio/newc-list/inputs/gnu-newc.cpio");
    defer testing.allocator.free(bytes);
    var broken: Broken = undefined;
    Broken.init(&broken, bytes);
    var scratch: [8]u8 = undefined;
    var r = cpio.Reader.init(testing.allocator, &broken.interface, &scratch, .{});
    defer r.deinit();
    try testing.expectError(error.ReadFailed, r.next());
}

const Broken = struct {
    interface: Io.Reader,
    data: []const u8,
    buffer: [1]u8 = undefined,

    fn init(self: *Broken, data: []const u8) void {
        self.data = data;
        self.buffer = undefined;
        self.interface = .{ .vtable = &vtable, .buffer = &self.buffer, .seek = 0, .end = 0 };
    }

    const vtable: Io.Reader.VTable = .{ .stream = stream };

    fn stream(_: *Io.Reader, _: *Io.Writer, _: Io.Limit) Io.Reader.StreamError!usize {
        return error.ReadFailed;
    }
};

/// An `Io.Reader` that never yields more than three bytes per call, to prove
/// the archive parser has no hidden whole-buffer assumption.
const Tiny = struct {
    interface: Io.Reader,
    data: []const u8,
    pos: usize = 0,
    buffer: [1]u8 = undefined,

    fn init(self: *Tiny, data: []const u8) void {
        self.data = data;
        self.pos = 0;
        self.buffer = undefined;
        self.interface = .{ .vtable = &vtable, .buffer = &self.buffer, .seek = 0, .end = 0 };
    }

    const vtable: Io.Reader.VTable = .{ .stream = stream };

    fn stream(io_r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *Tiny = @fieldParentPtr("interface", io_r);
        if (self.pos == self.data.len) return error.EndOfStream;
        const n = @min(@min(limit.minInt(self.data.len - self.pos), 3), self.data.len - self.pos);
        try w.writeAll(self.data[self.pos .. self.pos + n]);
        self.pos += n;
        return n;
    }
};

test "reading frees names and links when memory runs out" {
    const bytes = try fixture(testing.allocator, "tests/xsh-contract/cpio/newc-list/inputs/gnu-newc.cpio");
    defer testing.allocator.free(bytes);
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator, archive: []const u8) !void {
            var input = Io.Reader.fixed(archive);
            var r = cpio.Reader.init(gpa, &input, &.{}, .{});
            defer r.deinit();
            while (try r.next()) |_| {}
        }
    }.run, .{bytes});
}
