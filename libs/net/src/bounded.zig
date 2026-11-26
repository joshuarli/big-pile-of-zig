//! Bounded reads, ported from `LilithSemi/zurl@05e334d:lib/zurl-net/bounded.zig`.
//!
//! The donor's connection setup and TCP dial helpers are replaced by
//! `runtime.Operation` phases: the one deadline still covers every wait, and a
//! late reader still leaves its bytes in the caller's buffer. Everything else
//! keeps the donor's contract, including its read limits and error names.

const std = @import("std");
const Io = std.Io;

/// Returns the shorter of the caller's stall window and the package ceiling.
///
/// A zero speed limit or zero speed time disables the caller's window, not the
/// package ceiling: an unbounded read is a peer holding the operation forever.
pub fn stallTimeout(low_speed_limit: u64, low_speed_time_s: u32, ceiling_s: u32) Io.Timeout {
    const seconds: u32 = if (low_speed_limit == 0 or low_speed_time_s == 0)
        ceiling_s
    else
        @min(low_speed_time_s, ceiling_s);
    return .{ .duration = .{ .raw = .fromSeconds(seconds), .clock = .awake } };
}

pub const ReadError = error{
    OutOfMemory,
    StreamTooLong,
    ReadFailed,
    OperationTimedOut,
    ReadTimeoutUnsupported,
    Canceled,
};

pub const LineError = ReadError || error{ EndOfStream, LineTooLong };
pub const ExactError = ReadError || error{EndOfStream};
pub const WaitError = ReadError || error{EndOfStream};

/// Reads one line into `out`, stripping CRLF or LF, bounded by `stall` and by
/// `out.len`. A line longer than `out.len` is `error.LineTooLong` and its bytes
/// are consumed, because the caller cannot resynchronise on a line it never
/// saw the end of.
pub fn readLine(r: *Io.Reader, io: Io, out: []u8, stall: Io.Timeout) LineError![]u8 {
    var at: usize = 0;
    while (true) {
        const held = r.buffered();
        if (held.len == 0) {
            try fill(r, io, stall);
            continue;
        }
        const room = out.len - at;
        if (std.mem.indexOfScalar(u8, held, '\n')) |i| {
            const take = i + 1;
            if (take > room) return error.LineTooLong;
            @memcpy(out[at..][0..take], held[0..take]);
            at += take;
            r.toss(take);
            return stripLineEnding(out[0..at]);
        }
        if (held.len >= room) return error.LineTooLong;
        @memcpy(out[at..][0..held.len], held);
        at += held.len;
        r.toss(held.len);
    }
}

/// Fills `out` exactly, bounded by `stall`. A short stream is
/// `error.EndOfStream` with no partial count reported.
pub fn readExact(r: *Io.Reader, io: Io, out: []u8, stall: Io.Timeout) ExactError!void {
    var at: usize = 0;
    while (at < out.len) {
        const held = r.buffered();
        if (held.len == 0) {
            try fill(r, io, stall);
            continue;
        }
        const take = @min(held.len, out.len - at);
        @memcpy(out[at..][0..take], held[0..take]);
        at += take;
        r.toss(take);
    }
}

/// Reads until the peer closes, bounded by `max_bytes` and by a stall between
/// bytes. A transfer that keeps making progress has no total deadline; one
/// that stops making progress ends after `stall`.
pub fn readToEnd(
    r: *Io.Reader,
    io: Io,
    gpa: std.mem.Allocator,
    max_bytes: u64,
    stall: Io.Timeout,
) ReadError![]u8 {
    var collected: std.ArrayList(u8) = .empty;
    errdefer collected.deinit(gpa);
    while (true) {
        const held = r.buffered();
        if (held.len != 0) {
            if (@as(u64, held.len) > max_bytes - collected.items.len) return error.StreamTooLong;
            collected.appendSlice(gpa, held) catch return error.OutOfMemory;
            r.toss(held.len);
            continue;
        }
        fill(r, io, stall) catch |err| switch (err) {
            error.EndOfStream => break,
            else => |rest| return rest,
        };
    }
    return collected.toOwnedSlice(gpa) catch error.OutOfMemory;
}

/// Waits for at least one buffered byte, bounded by `stall`.
pub fn waitForBytes(r: *Io.Reader, io: Io, stall: Io.Timeout) WaitError!void {
    if (r.buffered().len != 0) return;
    return fill(r, io, stall);
}

fn stripLineEnding(line: []u8) []u8 {
    var end = line.len;
    if (end > 0 and line[end - 1] == '\n') end -= 1;
    if (end > 0 and line[end - 1] == '\r') end -= 1;
    return line[0..end];
}

/// Races one fill against the stall deadline. A fill that finishes at the
/// deadline leaves its bytes in the reader; `endFill` discards the losing task
/// without touching those bytes.
fn fill(r: *Io.Reader, io: Io, stall: Io.Timeout) (ReadError || error{EndOfStream})!void {
    switch (stall) {
        .none => return fillTask(r),
        else => {},
    }

    var results: [2]FillRace = undefined;
    var race: Io.Select(FillRace) = .init(io, &results);
    race.concurrent(.fill, fillTask, .{r}) catch return error.ReadTimeoutUnsupported;
    race.concurrent(.deadline, deadlineTask, .{ io, stall }) catch {
        endFill(&race);
        return error.ReadTimeoutUnsupported;
    };

    const first = race.await() catch |err| switch (err) {
        error.Canceled => {
            endFill(&race);
            return error.Canceled;
        },
    };
    switch (first) {
        .fill => |result| {
            endFill(&race);
            return result;
        },
        .deadline => |slept| {
            endFill(&race);
            slept catch |err| switch (err) {
                error.Canceled => return error.Canceled,
            };
            return error.OperationTimedOut;
        },
    }
}

fn fillTask(r: *Io.Reader) Io.Reader.Error!void {
    return r.fill(1);
}

const FillRace = union(enum) {
    fill: Io.Reader.Error!void,
    deadline: Io.Cancelable!void,
};

fn endFill(race: *Io.Select(FillRace)) void {
    while (race.cancel()) |_| {}
}

fn deadlineTask(io: Io, timeout: Io.Timeout) Io.Cancelable!void {
    return timeout.sleep(io);
}

const testing = std.testing;

test "a stall bound of none reads to the end of the stream" {
    var source: Io.Reader = .fixed("hello, gopher");
    var collected: std.ArrayList(u8) = .empty;
    defer collected.deinit(testing.allocator);
    while (true) {
        fill(&source, testing.io, .none) catch |err| switch (err) {
            error.EndOfStream => break,
            else => return err,
        };
        const held = source.buffered();
        try collected.appendSlice(testing.allocator, held);
        source.toss(held.len);
    }
    try testing.expectEqualStrings("hello, gopher", collected.items);
}

test "readLine takes a CRLF ending and a bare LF ending off the same way" {
    var source: Io.Reader = .fixed("220 Ready\r\n331 Password\nlast\r\n");
    var line: [64]u8 = undefined;
    try testing.expectEqualStrings("220 Ready", try readLine(&source, testing.io, &line, .none));
    try testing.expectEqualStrings("331 Password", try readLine(&source, testing.io, &line, .none));
    try testing.expectEqualStrings("last", try readLine(&source, testing.io, &line, .none));
    try testing.expectError(error.EndOfStream, readLine(&source, testing.io, &line, .none));
}

test "readLine keeps an empty line and a CR inside the text" {
    var source: Io.Reader = .fixed("\r\na\rb\r\n");
    var line: [64]u8 = undefined;
    try testing.expectEqualStrings("", try readLine(&source, testing.io, &line, .none));
    try testing.expectEqualStrings("a\rb", try readLine(&source, testing.io, &line, .none));
}

test "a line of exactly the bound is read, and one byte past it is refused" {
    {
        var source: Io.Reader = .fixed("abcd\r\n");
        var line: [6]u8 = undefined;
        try testing.expectEqualStrings("abcd", try readLine(&source, testing.io, &line, .none));
    }
    {
        var source: Io.Reader = .fixed("abcde\r\n");
        var line: [6]u8 = undefined;
        try testing.expectError(error.LineTooLong, readLine(&source, testing.io, &line, .none));
    }
}

test "a peer that writes no line ending at all is refused and never read forever" {
    var storage: [4096]u8 = undefined;
    @memset(&storage, 'x');
    var source: Io.Reader = .fixed(&storage);
    var line: [64]u8 = undefined;
    try testing.expectError(error.LineTooLong, readLine(&source, testing.io, &line, .none));
}

test "readExact fills the buffer and never reads past it" {
    var source: Io.Reader = .fixed("0123456789rest of the stream\r\n");
    var out: [10]u8 = undefined;
    try readExact(&source, testing.io, &out, .none);
    try testing.expectEqualStrings("0123456789", &out);
    var line: [64]u8 = undefined;
    try testing.expectEqualStrings("rest of the stream", try readLine(&source, testing.io, &line, .none));
}

test "readExact reads a count that holds a line ending, because a literal may" {
    var source: Io.Reader = .fixed("a\r\nb\r\n");
    var out: [3]u8 = undefined;
    try readExact(&source, testing.io, &out, .none);
    try testing.expectEqualStrings("a\r\n", &out);
    var line: [64]u8 = undefined;
    try testing.expectEqualStrings("b", try readLine(&source, testing.io, &line, .none));
}

test "readExact reports a peer that closes before the count is filled" {
    var source: Io.Reader = .fixed("012");
    var out: [10]u8 = undefined;
    try testing.expectError(error.EndOfStream, readExact(&source, testing.io, &out, .none));
}

test "readExact of nothing reads nothing and asks the peer for nothing" {
    var source: Io.Reader = .fixed("");
    var out: [0]u8 = undefined;
    try readExact(&source, testing.io, &out, .none);
}

test "readLine joins a line the peer wrote in pieces" {
    const Pieces = struct {
        parts: []const []const u8,
        at: usize,
        reader: Io.Reader,

        fn stream(io_r: *Io.Reader, w: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
            _ = limit;
            const self: *@This() = @alignCast(@fieldParentPtr("reader", io_r));
            if (self.at == self.parts.len) return error.EndOfStream;
            const part = self.parts[self.at];
            self.at += 1;
            try w.writeAll(part);
            return part.len;
        }
    };
    var buffer: [64]u8 = undefined;
    var pieces: Pieces = .{
        .parts = &.{ "227 Entering ", "Passive Mode ", "(127,0,0,1,4,1)\r\nnext\r\n" },
        .at = 0,
        .reader = .{ .vtable = &.{ .stream = Pieces.stream }, .buffer = &buffer, .seek = 0, .end = 0 },
    };
    var line: [128]u8 = undefined;
    try testing.expectEqualStrings(
        "227 Entering Passive Mode (127,0,0,1,4,1)",
        try readLine(&pieces.reader, testing.io, &line, .none),
    );
    try testing.expectEqualStrings("next", try readLine(&pieces.reader, testing.io, &line, .none));
}
