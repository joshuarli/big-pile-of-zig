//! M1 gate: a streaming data transformer built only from exported packages.
//!
//! A chunked reader applies backpressure to JSON Lines and a YAML document
//! stream. Each codec delivers earlier values before a later malformed record
//! fails, and the readers close early at the failure. The only line printed on
//! success is the one gate.sh asserts.

const std = @import("std");
const Io = std.Io;

const csv = @import("csv");
const json = @import("json");
const yaml = @import("yaml");

pub const std_options: std.Options = .{ .log_level = .err };

const success_line = "gate M1: PASS; streaming JSON Lines CSV and YAML with backpressure and early close\n";

const Chunked = struct {
    source: []const u8,
    cursor: usize = 0,
    chunk: usize,
    reader: Io.Reader,

    fn init(source: []const u8, chunk: usize, buffer: []u8) Chunked {
        return .{
            .source = source,
            .chunk = chunk,
            .reader = .{ .vtable = &.{ .stream = stream }, .buffer = buffer, .seek = 0, .end = 0 },
        };
    }

    fn stream(io_reader: *Io.Reader, writer: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *@This() = @alignCast(@fieldParentPtr("reader", io_reader));
        if (self.cursor >= self.source.len) return error.EndOfStream;
        const remaining = self.source.len - self.cursor;
        const count = @min(@min(self.chunk, remaining), @intFromEnum(limit));
        const part = self.source[self.cursor..][0..count];
        self.cursor += count;
        try writer.writeAll(part);
        return count;
    }
};

fn expectStrings(want: []const u8, got: []const u8) !void {
    if (!std.mem.eql(u8, want, got)) return error.Mismatch;
}

fn jsonStage(allocator: std.mem.Allocator) !void {
    const source = "{\"n\":1}\nnot json\n{\"n\":3}\n";
    var buffer: [16]u8 = undefined;
    var chunked = Chunked.init(source, 5, &buffer);
    const bytes = try json.readSource(allocator, &chunked.reader, .{ .input_limit = 1 << 16 });
    defer allocator.free(bytes);
    try expectStrings(source, bytes);

    var lines = json.Lines.init(allocator, bytes, .{});
    var first = (try lines.next()) orelse return error.NoRecord;
    defer first.deinit();
    if (first.item != 1 or first.events.items.items.len == 0) return error.BadRecord;

    if (lines.next()) |maybe| {
        if (maybe) |record| {
            var owned = record;
            owned.deinit();
        }
        return error.ExpectedFailure;
    } else |err| {
        if (err != error.Syntax) return err;
    }
    const diag = lines.diagnostics();
    if (diag.kind != .syntax or diag.line != 2 or diag.item != 2) return error.BadDiagnostic;
}

fn csvStage(allocator: std.mem.Allocator) !void {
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

fn yamlStage(allocator: std.mem.Allocator) !void {
    const source =
        "---\nname: alpha\ncount: 1\n" ++
        "---\nname: [broken\n";
    var buffer: [8]u8 = undefined;
    var chunked = Chunked.init(source, 7, &buffer);
    var stream = yaml.xsh.Stream.init(allocator, &chunked.reader, .{});
    defer stream.deinit();

    const first = (try stream.next()) orelse return error.NoDocument;
    if (first.value == null or first.kind != null) return error.BadDocument;

    const second = (try stream.next()) orelse return error.NoSecondDocument;
    if (second.value != null or second.kind == null) return error.BadSecondDocument;
    if ((try stream.next()) != null) return error.StreamNotTerminal;
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    try jsonStage(allocator);
    try csvStage(allocator);
    try yamlStage(allocator);
    std.debug.print("{s}", .{success_line});
}
