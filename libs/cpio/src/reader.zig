//! Forward reader for newc and CRC-newc archives. It consumes any
//! `std.Io.Reader`, so a caller can stream an archive that is still arriving.
//!
//! Every header field is parsed as exactly eight hex digits. A name must end
//! in a NUL and have no NUL inside it; declared lengths are bounded and
//! checked against what the input actually supplies. CRC-newc payloads are
//! summed as they are read, including when the caller skips an entry, and a
//! disagreement is an error rather than a panic.
pub const Reader = @This();

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const fmt = @import("format.zig");
const entry_mod = @import("entry.zig");
const Entry = entry_mod.Entry;

pub const Options = struct {
    max_name_len: u32 = 64 * 1024,
    max_entry_size: u32 = 256 * 1024 * 1024,
    max_entries: u64 = 1024 * 1024,
};

pub const ReadError = error{
    /// Bad magic, a non-hex field, a name without one terminating NUL.
    InvalidHeader,
    /// The input ended inside a header, a name, a payload or its padding.
    Truncated,
    /// The magic is neither 070701 nor 070702.
    UnsupportedFormat,
    /// A declared length or count exceeds `Options`.
    LimitExceeded,
    /// A CRC-newc payload's byte sum disagrees with its header.
    ChecksumMismatch,
    /// Bytes after the trailer are not zero padding.
    InvalidTrailer,
    /// The archive's input failed; its own error says why.
    ReadFailed,
    OutOfMemory,
};

pub const ContentError = error{ Truncated, ChecksumMismatch };

gpa: Allocator,
input: *Io.Reader,
options: Options,
offset: u64 = 0,
entries: u64 = 0,
checked: u64 = 0,
verified: u64 = 0,
done: bool = false,
name: []u8 = &.{},
link: []u8 = &.{},
content: Contents,

/// `buffer` is scratch for the contents reader and stays owned by the caller.
/// The reader borrows `input` and frees its own name and link buffers in
/// `deinit`.
pub fn init(gpa: Allocator, input: *Io.Reader, buffer: []u8, options: Options) Reader {
    return .{
        .gpa = gpa,
        .input = input,
        .options = options,
        .content = .{ .interface = .{ .vtable = &Contents.vtable, .buffer = buffer, .seek = 0, .end = 0 } },
    };
}

pub fn deinit(r: *Reader) void {
    r.gpa.free(r.name);
    r.gpa.free(r.link);
    r.* = undefined;
}

/// The next member, or null after the trailer. Stop at the first error. The
/// entry's name and link borrow from the reader: they are invalidated by the
/// next call and freed by `deinit`.
pub fn next(r: *Reader) ReadError!?Entry {
    if (r.done) return null;
    try r.skipRest();
    r.gpa.free(r.name);
    r.name = &.{};
    r.gpa.free(r.link);
    r.link = &.{};

    var block: [fmt.header_len]u8 = undefined;
    r.input.readSliceAll(&block) catch |e| switch (e) {
        error.EndOfStream => return error.Truncated,
        error.ReadFailed => return error.ReadFailed,
    };
    r.offset += fmt.header_len;

    const format = fmt.magic(&block) orelse return error.UnsupportedFormat;
    const mode = try number(&block, .mode);
    const uid = try number(&block, .uid);
    const gid = try number(&block, .gid);
    const nlink = try number(&block, .nlink);
    const mtime = try number(&block, .mtime);
    const size = try number(&block, .size);
    const devmajor = try number(&block, .devmajor);
    const devminor = try number(&block, .devminor);
    const rdevmajor = try number(&block, .rdevmajor);
    const rdevminor = try number(&block, .rdevminor);
    const namesize = try number(&block, .namesize);
    const check = try number(&block, .check);

    if (namesize == 0) return error.InvalidHeader;
    if (namesize > r.options.max_name_len or size > r.options.max_entry_size) return error.LimitExceeded;
    if (r.entries >= r.options.max_entries) return error.LimitExceeded;

    r.name = r.gpa.alloc(u8, namesize) catch return error.OutOfMemory;
    r.input.readSliceAll(r.name) catch |e| switch (e) {
        error.EndOfStream => return error.Truncated,
        error.ReadFailed => return error.ReadFailed,
    };
    r.offset += namesize;
    if (r.name[r.name.len - 1] != 0 or
        std.mem.indexOfScalar(u8, r.name[0 .. r.name.len - 1], 0) != null) return error.InvalidHeader;
    const name = r.name[0 .. r.name.len - 1];
    try r.skipInput(@intCast(fmt.pad4(fmt.header_len + namesize)));

    if (std.mem.eql(u8, name, fmt.trailer)) {
        try r.finish();
        return null;
    }

    var e: Entry = .{
        .name = name,
        .kind = fmt.kindOf(mode),
        .mode = mode & 0o7777,
        .inode = try number(&block, .inode),
        .uid = uid,
        .gid = gid,
        .nlink = nlink,
        .mtime = mtime,
        .device = .{ .major = devmajor, .minor = devminor },
        .rdev = .{ .major = rdevmajor, .minor = rdevminor },
        .size = size,
        .format = format,
    };
    const crc = fmt.isCrc(format);
    if (crc) r.checked += 1;

    if (e.kind == .symlink) {
        r.link = r.gpa.alloc(u8, size) catch return error.OutOfMemory;
        r.input.readSliceAll(r.link) catch |read_err| switch (read_err) {
            error.EndOfStream => return error.Truncated,
            error.ReadFailed => return error.ReadFailed,
        };
        r.offset += size;
        if (crc and fmt.byteSum(r.link) != check) return error.ChecksumMismatch;
        if (crc) r.verified += 1;
        e.link = r.link;
        try r.skipInput(@intCast(fmt.pad4(size)));
    } else {
        const c = &r.content;
        c.* = .{
            .interface = c.interface,
            .input = r.input,
            .owner = r,
            .left = size,
            .padding = @intCast(fmt.pad4(size)),
            .expected = check,
            .checked = crc,
        };
        c.interface.seek = 0;
        c.interface.end = 0;
        if (crc and size == 0) {
            if (check != 0) return error.ChecksumMismatch;
            r.verified += 1;
            c.checked = false;
            c.done = true;
        }
    }
    r.entries += 1;
    return e;
}

/// The current member's payload, exactly `Entry.size` bytes. CRC-newc bytes
/// are checked at the end; a mismatch is reported as `error.ReadFailed` and
/// `err` then names `error.ChecksumMismatch`.
pub fn contents(r: *Reader) *Io.Reader {
    return &r.content.interface;
}

pub fn err(r: *const Reader) ?ContentError {
    return r.content.failure;
}

fn number(block: *const [fmt.header_len]u8, index: fmt.Field) ReadError!u32 {
    return fmt.field(block, index) catch error.InvalidHeader;
}

fn skipInput(r: *Reader, n: u64) ReadError!void {
    if (n == 0) return;
    r.input.discardAll64(n) catch |e| switch (e) {
        error.EndOfStream => return error.Truncated,
        error.ReadFailed => return error.ReadFailed,
    };
    r.offset += n;
}

/// Pass over what the caller left unread, still summing CRC-newc bytes.
fn skipRest(r: *Reader) ReadError!void {
    const c = &r.content;
    while (c.left != 0) {
        _ = c.pump(.unlimited, null) catch |e| switch (e) {
            error.ReadFailed => return mapFailure(c),
            error.EndOfStream => return error.Truncated,
            error.WriteFailed => unreachable,
        };
    }
    try r.skipInput(c.padding);
    c.left = 0;
    c.padding = 0;
    c.sum = 0;
    c.checked = false;
    c.done = false;
    c.failure = null;
}

fn finish(r: *Reader) ReadError!void {
    var tail: [8192]u8 = undefined;
    while (true) {
        const got = r.input.readSliceShort(&tail) catch return error.ReadFailed;
        r.offset += got;
        if (got == 0) break;
        for (tail[0..got]) |byte| if (byte != 0) return error.InvalidTrailer;
    }
    if (r.checked != r.verified) return error.ChecksumMismatch;
    r.done = true;
}

fn mapFailure(c: *const Contents) ReadError {
    return switch (c.failure orelse return error.ReadFailed) {
        error.Truncated => error.Truncated,
        error.ChecksumMismatch => error.ChecksumMismatch,
    };
}

pub const Contents = struct {
    interface: Io.Reader,
    input: *Io.Reader = undefined,
    owner: *Reader = undefined,
    left: u32 = 0,
    padding: u32 = 0,
    sum: u32 = 0,
    expected: u32 = 0,
    checked: bool = false,
    done: bool = false,
    failure: ?ContentError = null,

    const vtable: Io.Reader.VTable = .{ .stream = stream, .discard = discard };

    fn stream(io_r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const c: *Contents = @fieldParentPtr("interface", io_r);
        return c.pump(limit, w);
    }

    fn discard(io_r: *Io.Reader, limit: Io.Limit) Io.Reader.Error!usize {
        const c: *Contents = @fieldParentPtr("interface", io_r);
        return c.pump(limit, null) catch |e| switch (e) {
            error.WriteFailed => unreachable,
            else => |other| other,
        };
    }

    fn pump(c: *Contents, limit: Io.Limit, writer: ?*Io.Writer) Io.Reader.StreamError!usize {
        if (c.left == 0) return error.EndOfStream;
        var scratch: [4096]u8 = undefined;
        const want = @min(limit.minInt(@as(usize, c.left)), scratch.len);
        const n = c.input.readSliceShort(scratch[0..want]) catch |e| switch (e) {
            error.ReadFailed => return error.ReadFailed,
        };
        if (n == 0) {
            c.failure = error.Truncated;
            return error.ReadFailed;
        }
        if (writer) |w| try w.writeAll(scratch[0..n]);
        c.sum +%= fmt.byteSum(scratch[0..n]);
        c.left -= @intCast(n);
        c.owner.offset += n;
        if (c.left == 0) try c.complete();
        return n;
    }

    fn complete(c: *Contents) error{ReadFailed}!void {
        if (c.done) return;
        c.done = true;
        if (!c.checked) return;
        if (c.sum != c.expected) {
            c.failure = error.ChecksumMismatch;
            return error.ReadFailed;
        }
        c.owner.verified += 1;
    }
};

test "the reader refuses a missing NUL and a non-hex field" {
    var no_nul: [fmt.header_len]u8 = @splat('0');
    @memcpy(no_nul[0..6], fmt.magic_newc);
    @memcpy(no_nul[6 + 11 * 8 ..][0..8], "00000005");
    var bytes: [fmt.header_len + 5]u8 = undefined;
    @memcpy(bytes[0..fmt.header_len], &no_nul);
    @memcpy(bytes[fmt.header_len..], "a.txt");
    var input = Io.Reader.fixed(&bytes);
    var buffer: [8]u8 = undefined;
    var reader = init(std.testing.allocator, &input, &buffer, .{});
    defer reader.deinit();
    try std.testing.expectError(error.InvalidHeader, reader.next());

    var non_hex: [fmt.header_len]u8 = @splat('0');
    @memcpy(non_hex[0..6], fmt.magic_newc);
    @memcpy(non_hex[6 + 6 * 8 ..][0..8], "ZZZZZZZZ");
    @memcpy(non_hex[6 + 11 * 8 ..][0..8], "00000006");
    var bad: [fmt.header_len + 6]u8 = undefined;
    @memcpy(bad[0..fmt.header_len], &non_hex);
    @memcpy(bad[fmt.header_len..], "a.txt\x00");
    var bad_input = Io.Reader.fixed(&bad);
    var bad_reader = init(std.testing.allocator, &bad_input, &buffer, .{});
    defer bad_reader.deinit();
    try std.testing.expectError(error.InvalidHeader, bad_reader.next());
}
