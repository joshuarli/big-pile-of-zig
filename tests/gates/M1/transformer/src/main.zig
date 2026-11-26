//! M1 gate: a streaming data transformer built only from exported packages.
//!
//! Three codec sequences are driven from reader-backed sources. No sequence
//! reads when it is constructed, each delivers its first value before the
//! source reaches EOF, and lookahead is bounded by a small reader buffer. A
//! later malformed record fails only after an earlier one was delivered. The
//! ledger proves that dropping a delivered record and abandoning a source that
//! fails mid-read releases every allocation. The only line printed on success
//! is the one gate.sh asserts.

const std = @import("std");
const Io = std.Io;

const csv = @import("csv");
const json = @import("json");
const yaml = @import("yaml");

pub const std_options: std.Options = .{ .log_level = .err };

const success_line = "gate M1: PASS; streaming JSON Lines CSV and YAML with backpressure and early close\n";

fn repeat(comptime byte: u8, comptime count: usize) [count]u8 {
    var out: [count]u8 = undefined;
    @memset(&out, byte);
    return out;
}

const tail_x = repeat('x', 200);
const first_field = repeat('a', 160);
const tail_y = repeat('y', 160);
const tail_z = repeat('z', 160);
const tail_q = repeat('q', 160);

/// A source that reveals at most `chunk` bytes per stream call and can be told
/// to fail after a byte count. `cursor` is what the source actually delivered,
/// so it is the lookahead evidence rather than a buffer position.
const Probe = struct {
    source: []const u8,
    cursor: usize = 0,
    chunk: usize,
    fail_after: ?usize = null,
    pulls: usize = 0,
    max_pull: usize = 0,
    reader: Io.Reader,

    fn init(source: []const u8, chunk: usize, buffer: []u8, fail_after: ?usize) Probe {
        return .{
            .source = source,
            .chunk = chunk,
            .fail_after = fail_after,
            .reader = .{ .vtable = &.{ .stream = stream }, .buffer = buffer, .seek = 0, .end = 0 },
        };
    }

    fn stream(io_reader: *Io.Reader, writer: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *@This() = @alignCast(@fieldParentPtr("reader", io_reader));
        if (self.fail_after) |at| {
            if (self.cursor >= at) return error.ReadFailed;
        }
        if (self.cursor >= self.source.len) return error.EndOfStream;
        const remaining = self.source.len - self.cursor;
        const count = @min(@min(self.chunk, remaining), @intFromEnum(limit));
        const part = self.source[self.cursor..][0..count];
        self.cursor += count;
        self.pulls += 1;
        self.max_pull = @max(self.max_pull, count);
        try writer.writeAll(part);
        return count;
    }

    fn atEof(self: *const Probe) bool {
        return self.cursor >= self.source.len;
    }
};

/// Counts live bytes so a leak is observable instead of assumed absent.
const Ledger = struct {
    child: std.mem.Allocator,
    live: usize = 0,

    fn allocator(ledger: *Ledger) std.mem.Allocator {
        return .{ .ptr = ledger, .vtable = &.{
            .alloc = alloc,
            .free = free,
            .resize = resize,
            .remap = remap,
        } };
    }

    fn alloc(ptr: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const ledger: *Ledger = @ptrCast(@alignCast(ptr));
        const memory = ledger.child.rawAlloc(len, alignment, ret_addr) orelse return null;
        ledger.live += len;
        return memory;
    }

    fn free(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const ledger: *Ledger = @ptrCast(@alignCast(ptr));
        ledger.live -= memory.len;
        ledger.child.rawFree(memory, alignment, ret_addr);
    }

    fn resize(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const ledger: *Ledger = @ptrCast(@alignCast(ptr));
        if (!ledger.child.rawResize(memory, alignment, new_len, ret_addr)) return false;
        ledger.live = ledger.live - memory.len + new_len;
        return true;
    }

    fn remap(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const ledger: *Ledger = @ptrCast(@alignCast(ptr));
        const mapped = ledger.child.rawRemap(memory, alignment, new_len, ret_addr) orelse return null;
        ledger.live = ledger.live - memory.len + new_len;
        return mapped;
    }
};

fn expectStrings(want: []const u8, got: []const u8) !void {
    if (!std.mem.eql(u8, want, got)) return error.Mismatch;
}

/// The CSV parser owns its reader by value, so the state is reached through
/// the buffer slice rather than through the reader's address.
const CsvState = struct {
    source: []const u8,
    cursor: usize = 0,
    chunk: usize,
    pulls: usize = 0,
    max_pull: usize = 0,
    fail_after: ?usize = null,
    bytes: [8]u8 = undefined,

    fn reader(state: *CsvState) Io.Reader {
        return .{ .vtable = &.{ .stream = stream }, .buffer = &state.bytes, .seek = 0, .end = 0 };
    }

    fn stream(io_reader: *Io.Reader, writer: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const bytes_ptr: *[8]u8 = @ptrCast(io_reader.buffer.ptr);
        const state: *CsvState = @alignCast(@fieldParentPtr("bytes", bytes_ptr));
        if (state.fail_after) |at| {
            if (state.cursor >= at) return error.ReadFailed;
        }
        if (state.cursor >= state.source.len) return error.EndOfStream;
        const remaining = state.source.len - state.cursor;
        const count = @min(@min(state.chunk, remaining), @intFromEnum(limit));
        const part = state.source[state.cursor..][0..count];
        state.cursor += count;
        state.pulls += 1;
        state.max_pull = @max(state.max_pull, count);
        try writer.writeAll(part);
        return count;
    }
};

const JsonFrame = struct {
    const max_line = 256;

    reader: *Io.Reader,
    storage: [max_line]u8 = undefined,
    used: usize = 0,
    eof: bool = false,

    /// Construction only borrows the reader. The first read happens in `next`.
    fn init(reader: *Io.Reader) JsonFrame {
        return .{ .reader = reader };
    }

    /// Copies one line into `out` before advancing the internal window, so a
    /// delivered line stays valid while the caller parses it.
    fn next(self: *JsonFrame, out: []u8, line_number: *usize) !?[]const u8 {
        while (true) {
            if (std.mem.indexOfScalar(u8, self.storage[0..self.used], '\n')) |at| {
                var text: []const u8 = self.storage[0..at];
                if (text.len != 0 and text[text.len - 1] == '\r') text = text[0 .. text.len - 1];
                text = std.mem.trim(u8, text, " \t");
                if (text.len > out.len) return error.Limit;
                @memcpy(out[0..text.len], text);
                const left = self.used - (at + 1);
                std.mem.copyForwards(u8, &self.storage, self.storage[at + 1 ..][0..left]);
                self.used = left;
                line_number.* += 1;
                if (text.len == 0) continue;
                return out[0..text.len];
            }
            if (self.used == self.storage.len) return error.Limit;
            var chunk: [8]u8 = undefined;
            const got = self.reader.readSliceShort(&chunk) catch return error.Io;
            if (got == 0) {
                self.eof = true;
                break;
            }
            @memcpy(self.storage[self.used..][0..got], chunk[0..got]);
            self.used += got;
        }
        if (self.used == 0) return null;
        line_number.* += 1;
        const text: []const u8 = std.mem.trim(u8, self.storage[0..self.used], " \t");
        self.used = 0;
        if (text.len == 0) return null;
        if (text.len > out.len) return error.Limit;
        @memcpy(out[0..text.len], text);
        return out[0..text.len];
    }
};

const lookahead_limit = 32;
const csv_lookahead_limit = 256;
const chunk_size = 7;

fn jsonStage(ledger: *Ledger) !void {
    const allocator = ledger.allocator();
    const source = "{\"n\":1}\nnot json\n{\"tail\":\"" ++ tail_x ++ "\"}\n";
    var storage: [16]u8 = undefined;
    var probe = Probe.init(source, chunk_size, &storage, null);
    var frame = JsonFrame.init(&probe.reader);
    if (probe.cursor != 0) return error.ConsumedAtConstruction;
    if (ledger.live != 0) return error.AllocationAtConstruction;

    var line_number: usize = 0;
    var line_storage: [JsonFrame.max_line]u8 = undefined;
    var diagnostics: json.Diagnostics = .{};
    const first_text = (try frame.next(&line_storage, &line_number)) orelse return error.NoRecord;
    var first = try json.parseToEvents(allocator, first_text, .{}, &diagnostics);
    var found_integer = false;
    for (first.items.items) |event| switch (event) {
        .integer => |value| {
            if (value == 1) found_integer = true;
        },
        else => {},
    };
    if (!found_integer) return error.BadRecord;
    if (line_number != 1) return error.BadLine;
    if (probe.atEof()) return error.RecordAtEof;
    if (probe.cursor > lookahead_limit) return error.LookaheadUnbounded;
    if (probe.max_pull > chunk_size) return error.BackpressureBroken;

    // Dropping the first record releases its events before the source moves on.
    first.deinit();
    if (ledger.live != 0) return error.DropLeaked;
    const before_late = probe.cursor;
    const late_text = (try frame.next(&line_storage, &line_number)) orelse return error.NoLateRecord;
    var events = json.parseToEvents(allocator, late_text, .{}, &diagnostics) catch |err| {
        if (err != error.Syntax) return err;
        if (diagnostics.kind != .syntax or line_number != 2) return error.BadDiagnostic;
        if (probe.cursor <= before_late) return error.LateNotRead;
        if (probe.atEof()) return error.TrailingRecordConsumed;
        return;
    };
    events.deinit();
    return error.ExpectedFailure;
}

fn csvDocumentStage(allocator: std.mem.Allocator) !void {
    // The document codec and its strict UTF-8 and quote checks stay in scope.
    const valid = "name,count\nalpha,1\nbeta,2\n";
    var document = try csv.xsh.decode(allocator, valid, .{});
    defer document.deinit(allocator);
    if (document.columns.len != 2 or document.records.len != 2) return error.BadCsv;

    const names = [_][]const u8{ "name", "count" };
    const rows = [_]csv.xsh.NamedRow{
        .{ .names = &names, .fields = &.{ "alpha", "1" } },
        .{ .names = &names, .fields = &.{ "beta", "2" } },
    };
    const encoded = try csv.xsh.encode(allocator, &names, true, &rows, .{});
    defer allocator.free(encoded);
    try expectStrings(valid, encoded);

    const malformed = "name,count\n\"unterminated,1\n";
    if (csv.xsh.decode(allocator, malformed, .{})) |bad| {
        bad.deinit(allocator);
        return error.ExpectedFailure;
    } else |err| {
        if (err != error.Syntax) return err;
    }
}

fn csvStreamStage(ledger: *Ledger) !void {
    const allocator = ledger.allocator();
    // A long first row keeps the malformed row outside the parser's initial
    // two-chunk lookahead, so an earlier record really is delivered first.
    const source = "name,count\n" ++ first_field ++ ",1\n" ++ "bad\"field,2\n" ++ "tail," ++ tail_y ++ "\n";
    var state = CsvState{ .source = source, .chunk = chunk_size };
    var parser = csv.zero_allocs.stream.init(state.reader(), std.Io.Writer, .{});
    if (state.cursor != 0) return error.ConsumedAtConstruction;
    if (ledger.live != 0) return error.AllocationAtConstruction;

    var field_buffer: [256]u8 = undefined;
    var field_writer: std.Io.Writer = .fixed(&field_buffer);
    var first_row: [2][]const u8 = undefined;
    var owned: [2][]const u8 = undefined;
    var owned_len: usize = 0;
    defer for (owned[0..owned_len]) |field| allocator.free(field);
    var row_len: usize = 0;
    var rows: usize = 0;
    var fields: usize = 0;
    while (!parser.done()) {
        field_writer.end = 0;
        parser.next(&field_writer) catch |err| {
            if (err == error.UnexpectedQuote or err == error.Syntax) {
                if (rows == 0) return error.LateCsvFailureMissing;
                if (state.cursor >= source.len) return error.TrailingCsvConsumed;
                return;
            }
            return err;
        };
        fields += 1;
        if (rows == 0 and row_len < first_row.len) {
            owned[owned_len] = try allocator.dupe(u8, field_writer.buffered());
            first_row[row_len] = owned[owned_len];
            owned_len += 1;
            row_len += 1;
        }
        if (parser.atRowEnd()) {
            rows += 1;
            if (rows == 1) {
                try expectStrings("name", first_row[0]);
                try expectStrings("count", first_row[1]);
                if (state.cursor >= source.len) return error.CsvRecordAtEof;
                if (state.cursor > csv_lookahead_limit) return error.CsvLookaheadUnbounded;
                if (state.max_pull > chunk_size) return error.CsvBackpressureBroken;
            }
            row_len = 0;
        }
    }
    return error.ExpectedFailure;
}

fn csvBackpressureStage() !void {
    const source = "name,description\nalpha,0123456789abcdef\n";
    var state = CsvState{ .source = source, .chunk = chunk_size };
    var parser = csv.zero_allocs.stream.init(state.reader(), std.Io.Writer, .{});
    var tiny: [4]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&tiny);
    var saw_no_space = false;
    while (!parser.done()) {
        writer.end = 0;
        parser.next(&writer) catch |err| {
            if (err == error.NoSpaceLeft or err == error.WriteFailed) {
                saw_no_space = true;
                break;
            }
            return err;
        };
    }
    if (!saw_no_space) return error.BackpressureNotObserved;
}

fn yamlStage(ledger: *Ledger) !void {
    const allocator = ledger.allocator();
    const source =
        "---\nname: alpha\ncount: 1\n" ++
        "---\nname: [broken\n" ++
        "---\ntail: [" ++ tail_y ++ "]\n";
    var storage: [8]u8 = undefined;
    var probe = Probe.init(source, chunk_size, &storage, null);
    var stream = yaml.xsh.Stream.init(allocator, &probe.reader, .{});
    if (probe.cursor != 0) return error.ConsumedAtConstruction;
    const baseline = ledger.live;

    const first = (try stream.next()) orelse return error.NoDocument;
    if (first.value == null or first.kind != null) return error.BadDocument;
    if (first.index != 1) return error.BadDocumentIndex;
    if (probe.cursor == 0) return error.NotReaderBacked;
    if (probe.max_pull > chunk_size) return error.YamlBackpressureBroken;
    const after_first = probe.cursor;

    // The later malformed document is decoded only when asked for, from the
    // stream's one-document lookahead, not while the first is delivered.
    const second = (try stream.next()) orelse return error.NoSecondDocument;
    if (second.value != null or second.kind != .syntax) return error.LateYamlNotFailed;
    if (second.index != 2) return error.BadSecondDocumentIndex;
    if (probe.cursor != after_first) return error.LookaheadDecodedEarly;
    stream.deinit();
    if (ledger.live != baseline) return error.YamlCloseLeaked;
}

fn yamlEarlyDropStage(ledger: *Ledger) !void {
    const allocator = ledger.allocator();
    const source = "---\nname: alpha\n" ++ "---\nname: [" ++ tail_z ++ "]\n";
    var storage: [8]u8 = undefined;
    var probe = Probe.init(source, chunk_size, &storage, null);
    var stream = yaml.xsh.Stream.init(allocator, &probe.reader, .{});
    if (probe.cursor != 0) return error.ConsumedAtConstruction;
    const baseline = ledger.live;
    const first = (try stream.next()) orelse return error.NoDocument;
    if (first.value == null) return error.BadDocument;
    const delivered = probe.cursor;
    // Drop without ever asking for the second document.
    stream.deinit();
    if (probe.cursor != delivered) return error.DropContinuedReading;
    if (ledger.live != baseline) return error.EarlyDropLeaked;
}

fn cancellationStage(ledger: *Ledger) !void {
    const allocator = ledger.allocator();
    const source = "{\"n\":1}\n{\"n\":2}\n" ++ tail_q ++ "\n";

    // A reader that fails mid-source ends each codec on an I/O error, and the
    // cleanup of every abandoned sequence is charged back to the ledger.
    var storage: [8]u8 = undefined;
    var probe = Probe.init(source, chunk_size, &storage, 12);
    var frame = JsonFrame.init(&probe.reader);
    var line_number: usize = 0;
    var line_storage: [JsonFrame.max_line]u8 = undefined;
    const baseline = ledger.live;
    while (true) {
        const text = frame.next(&line_storage, &line_number) catch |err| {
            if (err != error.Io) return err;
            break;
        };
        if (text == null) return error.CancelNotObserved;
        var diagnostics: json.Diagnostics = .{};
        var events = try json.parseToEvents(allocator, text.?, .{}, &diagnostics);
        events.deinit();
    }
    if (ledger.live != baseline) return error.JsonCancelLeaked;

    var yaml_storage: [8]u8 = undefined;
    var yaml_probe = Probe.init(source, chunk_size, &yaml_storage, 12);
    var stream = yaml.xsh.Stream.init(allocator, &yaml_probe.reader, .{});
    while (true) {
        _ = stream.next() catch |err| {
            if (err != error.Io) return err;
            break;
        };
    }
    stream.deinit();
    if (ledger.live != baseline) return error.YamlCancelLeaked;
}

pub fn main(init: std.process.Init) !void {
    var ledger = Ledger{ .child = init.gpa };
    try jsonStage(&ledger);
    try csvDocumentStage(init.gpa);
    try csvStreamStage(&ledger);
    try csvBackpressureStage();
    try yamlStage(&ledger);
    try yamlEarlyDropStage(&ledger);
    try cancellationStage(&ledger);
    if (ledger.live != 0) return error.Leaked;
    std.debug.print("{s}", .{success_line});
}
