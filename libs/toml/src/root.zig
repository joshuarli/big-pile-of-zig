//! TOML 1.1.0 in Zig: a strict parser, a value tree, and a writer.
//!
//! `parseFromSlice` reads a document into a `Document`: a tree of `Value`s in
//! one arena. `stringify` writes a tree back out. The parser rejects every
//! document that breaks TOML 1.1.0. The writer emits TOML 1.0.0, so a 1.0
//! parser reads its output, and the parser reads that output back to an equal
//! tree.
//!
//! `parseToEvents` offers the same read as a flat event sequence, with the
//! `Event`, `Sink`, `EventList` and `Diagnostics` shape `libs/json` uses.
//! `checkXshPolicy` then applies the two representation differences XSH has
//! from TOML: calendar values are not representable, and a non-finite float
//! is an overflow.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const testing = std.testing;
const ArenaAllocator = std.heap.ArenaAllocator;

/// An event reader with the same shape as `libs/json`'s reader.
pub const events = @import("events.zig");
/// One token in a TOML event sequence.
pub const Event = events.Event;
/// A sink that receives events in document order.
pub const Sink = events.Sink;
/// An owned, flat sequence of events.
pub const EventList = events.EventList;
/// Budgets for one event read.
pub const EventOptions = events.Options;
/// What an event read can fail with.
pub const EventError = events.Error;
/// The stable classification of a read failure.
pub const Kind = Diagnostics.Kind;
/// Read one document into an owned event sequence.
pub const parseToEvents = events.parseToEvents;
/// Apply XSH's calendar and non-finite-float policy to an event sequence.
pub const checkXshPolicy = events.checkXshPolicy;

/// An array, with its elements in document order.
pub const Array = @import("value.zig").Array;
/// One of the four TOML datetime forms, down to the nanosecond.
pub const Datetime = @import("Datetime.zig");
/// Where a parse failed: the bytes, the position, and a message. The caller
/// owns this struct and passes it in `ParseOptions`.
pub const Diagnostics = @import("Diagnostics.zig");
/// Byte offsets into the source: the first offending byte and one past the last.
pub const Span = Diagnostics.Span;
const Parser = @import("Parser.zig");
/// A table, with its keys in the order the document declared them.
pub const Table = @import("value.zig").Table;
/// A TOML value: a table, an array, a scalar, or a datetime.
pub const Value = @import("value.zig").Value;
const Writer = @import("Writer.zig");

/// What a parse can return: the allocator failed, or the source breaks the
/// grammar. On `error.SyntaxError`, the `Diagnostics` the caller passed says
/// where.
pub const ParseError = Allocator.Error || error{SyntaxError};

/// How to parse a document.
// ast-grep-ignore: public-struct-field-default -- options bag: call sites override one knob
pub const ParseOptions = struct {
    /// Filled on `error.SyntaxError`. Untouched when the parse succeeds, and
    /// on `error.OutOfMemory`. Null means the caller wants only the error.
    diagnostics: ?*Diagnostics = null,
    /// Retain numeric UTC spelling for Datetime.writeCalendar.
    preserve_numeric_utc: bool = false,
};

/// A parsed document and the memory that holds it.
pub const Document = struct {
    /// The arena that owns every string, table, and array in `root`, when the
    /// document came from `parseFromSlice`. Null when it came from
    /// `parseFromSliceLeaky`, whose memory belongs to the caller.
    arena: ?ArenaAllocator,
    /// The root table.
    root: Value,

    /// Free the memory this document owns. Does nothing when the parse was
    /// leaky; that memory belongs to the allocator the caller passed.
    pub fn deinit(self: *Document) void {
        if (self.arena) |*arena| arena.deinit();
        self.* = undefined;
    }
};

/// Parse one TOML document.
///
/// Every string, table, and array is copied into an arena that the returned
/// `Document` owns, so the source may be freed as soon as this returns.
/// `Document.deinit` frees the arena. A document that breaks the grammar is
/// `error.SyntaxError`, and `options.diagnostics` says where.
pub fn parseFromSlice(
    allocator: Allocator,
    source: []const u8,
    options: ParseOptions,
) ParseError!Document {
    var arena: ArenaAllocator = .init(allocator);
    errdefer arena.deinit();
    var parser: Parser = .init(arena.allocator(), source, options.diagnostics);
    parser.preserve_numeric_utc = options.preserve_numeric_utc;
    const root = try parser.parse();
    return .{ .arena = arena, .root = root };
}

/// Parse one TOML document into memory the caller already owns.
///
/// Use this when the caller has an arena whose lifetime is known, such as a
/// request or a configuration load. The returned document owns nothing, and
/// `Document.deinit` does not free the caller's memory. The source is still
/// copied, so it may be freed as soon as this returns.
pub fn parseFromSliceLeaky(
    allocator: Allocator,
    source: []const u8,
    options: ParseOptions,
) ParseError!Document {
    var parser: Parser = .init(allocator, source, options.diagnostics);
    parser.preserve_numeric_utc = options.preserve_numeric_utc;
    const root = try parser.parse();
    return .{ .arena = null, .root = root };
}

/// What `stringify` can fail with: the sink, a value that is not a table, or
/// a tree nested deeper than the writer walks.
pub const StringifyError = Io.Writer.Error || error{ NotATable, NestingTooDeep };

/// Write `value` as a TOML document.
///
/// `value` must be a table; anything else is `error.NotATable`. Keys are
/// quoted only when the bare form cannot carry them. A table's values are
/// written before its sub-tables, which is what keeps the output a valid
/// document, so the order of a table's own keys relative to its sub-tables is
/// not preserved.
pub fn stringify(value: Value, writer: *Io.Writer) StringifyError!void {
    var out: Writer = .init(writer);
    try out.write(value);
}

/// Write a TOML table using the pinned XSH serializer's text conventions.
pub fn stringifyXsh(value: Value, writer: *Io.Writer) StringifyError!void {
    var out: Writer = .initXsh(writer);
    try out.write(value);
}

/// Encode a replacement value while retaining the source's TOML decorations.
/// Temporary allocations and the result live in `arena`.
pub const encodeWithSource = @import("SourceEditor.zig").encode;

test "source editing preserves BOM, scalar spelling and unchanged array elements" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const desired = try parseFromSliceLeaky(allocator,
        \\num = 16
        \\words = ["first", "next"]
        \\[group]
        \\enabled = true
        \\new = "added"
    , .{});
    var diagnostics: Diagnostics = .empty;
    const source = "\xef\xbb\xbf# leading\nnum = 0x10\nwords = ['first', 'last']\n\n[group] # retain\nenabled = false\nremove = 2\n\n# end\n";
    const expected = "\xef\xbb\xbf# leading\nnum = 0x10\nwords = ['first', \"next\"]\n\n[group] # retain\nenabled = true\nnew = \"added\"\n\n# end\n";
    try testing.expectEqualStrings(expected, try encodeWithSource(allocator, source, desired.root, &diagnostics));
}

test "parse a small document" {
    const source =
        \\# A document.
        \\name = "toml"
        \\version = 1.0
        \\tags = ["parse", "write"]
        \\
        \\[owner]
        \\login = "matt"
        \\joined = 1979-05-27T07:32:00Z
    ;
    var document = try parseFromSlice(testing.allocator, source, .{});
    defer document.deinit();

    const root = document.root.table;
    try testing.expectEqualStrings("toml", root.get("name").?.string);
    try testing.expectEqual(@as(f64, 1.0), root.get("version").?.float);
    const tags = root.get("tags").?.array;
    try testing.expectEqual(@as(u32, 2), tags.count());
    try testing.expectEqualStrings("write", tags.items.items[1].string);
    const owner = root.get("owner").?.table;
    try testing.expectEqualStrings("matt", owner.get("login").?.string);
    try testing.expectEqual(Datetime.Kind.offset, owner.get("joined").?.datetime.kind);
}

test "a syntax error fills the diagnostics the caller passed" {
    var diagnostics: Diagnostics = undefined;
    try testing.expectError(
        error.SyntaxError,
        parseFromSlice(testing.allocator, "a = 1\nb = \nc = 3\n", .{
            .diagnostics = &diagnostics,
        }),
    );
    try testing.expectEqual(@as(u32, 2), diagnostics.line);
    try testing.expectEqual(@as(u32, 5), diagnostics.column);
    try testing.expectEqual(@as(u32, 10), diagnostics.span.start);
    try testing.expect(diagnostics.message().len != 0);
}

test "invalid UTF-8 is reported at the start of the sequence" {
    var diagnostics: Diagnostics = undefined;
    // `E4 B8` opens a three-byte sequence and the space breaks it. The
    // diagnostic points at the lead byte, not at the byte that failed.
    try testing.expectError(
        error.SyntaxError,
        parseFromSlice(testing.allocator, "a = \"\xE4\xB8 x\"\n", .{
            .diagnostics = &diagnostics,
        }),
    );
    try testing.expectEqual(@as(u32, 1), diagnostics.line);
    try testing.expectEqual(@as(u32, 6), diagnostics.column);
    try testing.expectEqual(@as(u32, 5), diagnostics.span.start);

    // A lone continuation byte, and a sequence the document cuts short.
    try testing.expectError(
        error.SyntaxError,
        parseFromSlice(testing.allocator, "a = \"x\x80\"\n", .{
            .diagnostics = &diagnostics,
        }),
    );
    try testing.expectEqual(@as(u32, 7), diagnostics.column);
    try testing.expectEqual(@as(u32, 6), diagnostics.span.start);

    try testing.expectError(
        error.SyntaxError,
        parseFromSlice(testing.allocator, "a = \"x\xE4", .{
            .diagnostics = &diagnostics,
        }),
    );
    try testing.expectEqual(@as(u32, 7), diagnostics.column);
    try testing.expectEqual(@as(u32, 6), diagnostics.span.start);
}

test "a successful parse leaves the diagnostics alone" {
    var diagnostics: Diagnostics = .empty;
    diagnostics.line = 99;
    diagnostics.column = 7;
    var document = try parseFromSlice(testing.allocator, "a = 1\n", .{
        .diagnostics = &diagnostics,
    });
    defer document.deinit();
    try testing.expectEqual(@as(u32, 99), diagnostics.line);
    try testing.expectEqual(@as(u32, 7), diagnostics.column);
}

test "duplicate keys are rejected" {
    try testing.expectError(
        error.SyntaxError,
        parseFromSlice(testing.allocator, "a = 1\na = 2\n", .{}),
    );
}

test "the document does not borrow the source" {
    const allocator = testing.allocator;
    const source = try allocator.dupe(u8, "key = \"value\"\n");
    var document = try parseFromSlice(allocator, source, .{});
    allocator.free(source);
    defer document.deinit();
    try testing.expectEqualStrings("value", document.root.table.get("key").?.string);
}

test "parseFromSliceLeaky writes into the caller's allocator" {
    var arena: ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const document = try parseFromSliceLeaky(arena.allocator(), "a = 1\n", .{});
    try testing.expect(document.arena == null);
    try testing.expectEqual(@as(i64, 1), document.root.table.get("a").?.integer);
}

test "an inline table may span lines and hold a comment" {
    const source =
        \\tbl = {
        \\  # a comment between the brace and the first key
        \\  a = 1,
        \\  b = [1,
        \\       2],
        \\  c = {
        \\    d = 2,
        \\  },
        \\}
    ;
    var document = try parseFromSlice(testing.allocator, source, .{});
    defer document.deinit();

    const table = document.root.table.get("tbl").?.table;
    try testing.expectEqual(@as(i64, 1), table.get("a").?.integer);
    try testing.expectEqual(@as(u32, 2), table.get("b").?.array.count());
    try testing.expectEqual(@as(i64, 2), table.get("c").?.table.get("d").?.integer);
}

test "an inline table may end with a comma" {
    const source =
        \\one = { a = 1, }
        \\two = {
        \\  b = 2,
        \\}
    ;
    var document = try parseFromSlice(testing.allocator, source, .{});
    defer document.deinit();

    const root = document.root.table;
    try testing.expectEqual(@as(i64, 1), root.get("one").?.table.get("a").?.integer);
    try testing.expectEqual(@as(i64, 2), root.get("two").?.table.get("b").?.integer);
}

test "\\e is the escape character" {
    var document = try parseFromSlice(testing.allocator, "x = \"a\\eb\"\n", .{});
    defer document.deinit();
    try testing.expectEqualStrings("a\x1bb", document.root.table.get("x").?.string);
}

test "\\xHH is a codepoint up to 255" {
    const source = "x = \"\\x41\\xf8\\x00\\x7f\"\n";
    var document = try parseFromSlice(testing.allocator, source, .{});
    defer document.deinit();
    // \xHH is a codepoint, not a byte: U+00F8 is two UTF-8 bytes.
    try testing.expectEqualStrings("A\u{f8}\x00\x7f", document.root.table.get("x").?.string);
}

test "seconds are optional in times and datetimes" {
    const source =
        \\time = 07:32
        \\local = 1979-05-27T07:32
        \\offset = 1979-05-27 07:32Z
        \\fraction = 07:32:00.5
        \\full = 1979-05-27T07:32:00
    ;
    var document = try parseFromSlice(testing.allocator, source, .{});
    defer document.deinit();

    const root = document.root.table;
    const time = root.get("time").?.datetime;
    try testing.expectEqual(Datetime.Kind.local_time, time.kind);
    try testing.expectEqual(@as(u8, 7), time.hour);
    try testing.expectEqual(@as(u8, 32), time.minute);
    try testing.expectEqual(@as(u8, 0), time.second);

    const local = root.get("local").?.datetime;
    try testing.expectEqual(Datetime.Kind.local_datetime, local.kind);
    try testing.expectEqual(@as(u8, 0), local.second);

    const offset = root.get("offset").?.datetime;
    try testing.expectEqual(Datetime.Kind.offset, offset.kind);
    try testing.expectEqual(@as(u8, 0), offset.second);
    try testing.expectEqual(@as(i16, 0), offset.offset_minutes);

    try testing.expectEqual(@as(u32, 500_000_000), root.get("fraction").?.datetime.nanosecond);
    try testing.expectEqual(@as(u8, 0), root.get("full").?.datetime.nanosecond);
}

test "the writer emits TOML 1.0 for every 1.1 feature" {
    const source =
        \\esc = "\e"
        \\hex = "\x68\xe9"
        \\when = 07:32
        \\arr = [{a = 1},
        \\       {b = 2}]
        \\tbl = {
        \\  a = 1,
        \\}
    ;
    var document = try parseFromSlice(testing.allocator, source, .{});
    defer document.deinit();

    var buffer: [512]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    try stringify(document.root, &out);

    // No `\e`, no `\xHH`, seconds always present, and the inline table in
    // the array stays on one line. A TOML 1.0 parser reads every line.
    try testing.expectEqualStrings(
        "esc = \"\\u001b\"\n" ++
            "hex = \"h\u{e9}\"\n" ++
            "when = 07:32:00\n" ++
            "arr = [{a = 1}, {b = 2}]\n" ++
            "\n[tbl]\na = 1\n",
        out.buffered(),
    );
}

test "a number literal past the stack buffer still parses" {
    // 402 bytes with underscores: `cleanNumber` has to take an arena buffer.
    const source = "x = 1." ++ repeat("0_", 200) ++ "5\n";
    var document = try parseFromSlice(testing.allocator, source, .{});
    defer document.deinit();
    try testing.expectEqual(@as(f64, 1.0), document.root.table.get("x").?.float);
}

test "a key path deeper than the limit is a diagnostic" {
    var text: [256]u8 = undefined;
    var out: Io.Writer = .fixed(&text);
    try out.writeAll("a");
    for (0..32) |_| try out.writeAll(".a");
    try out.writeAll(" = 1\n");
    try testing.expectError(
        error.SyntaxError,
        parseFromSlice(testing.allocator, out.buffered(), .{}),
    );
}

test "an array nested past the limit is a diagnostic" {
    const source = "x = " ++ repeat("[", 129) ++ "1" ++ repeat("]", 129);
    try testing.expectError(error.SyntaxError, parseFromSlice(testing.allocator, source, .{}));
}

test "fuzz: the parser survives arbitrary bytes" {
    try testing.fuzz({}, fuzzParse, .{ .corpus = &.{
        "a = 1\n",
        "[[a]]\nb = \"x\"\n",
        "a = { b = [1, 2, \"three\"] }\n",
        "a = \"\"\"multi\nline\"\"\"\n",
        "tbl = {\n  a = 1,\n}\n",
        "esc = \"\\e and \\x41\"\n",
        "t = 07:32\n",
    } });
}

/// Parse the bytes, write whatever came out, and parse the written text again.
/// Bad input may fail; it must not panic, and anything the parser accepted
/// must survive its own writer.
fn fuzzParse(_: void, smith: *testing.Smith) anyerror!void {
    var buffer: [4096]u8 = undefined;
    const source = buffer[0..smith.slice(&buffer)];

    var first = parseFromSlice(testing.allocator, source, .{}) catch return;
    defer first.deinit();

    var output: Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();
    try stringify(first.root, &output.writer);

    var second = parseFromSlice(testing.allocator, output.written(), .{}) catch
        return error.FuzzRoundTripRejected;
    defer second.deinit();
    if (!Value.eql(first.root, second.root)) return error.FuzzRoundTripMismatch;
}

test "writer round-trips a document" {
    const source =
        \\title = "TOML Example"
        \\[owner]
        \\name = "Tom"
        \\dob = 1979-05-27T07:32:00-08:00
        \\[[products]]
        \\name = "Hammer"
        \\sku = 738594937
        \\[[products]]
        \\name = "Nail"
        \\[products.dimensions]
        \\width = 1.5
        \\tags = ["a", "b"]
    ;
    var first = try parseFromSlice(testing.allocator, source, .{});
    defer first.deinit();

    var buffer: [1024]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    try stringify(first.root, &out);

    var second = try parseFromSlice(testing.allocator, out.buffered(), .{});
    defer second.deinit();

    try testing.expect(Value.eql(first.root, second.root));
}

test {
    _ = @import("events.zig");
}

/// `s` repeated `n` times. Zig 0.17 removed the `**` array-repeat operator.
fn repeat(comptime s: []const u8, comptime n: usize) [s.len * n]u8 {
    var out: [s.len * n]u8 = undefined;
    for (0..n) |i| @memcpy(out[i * s.len ..][0..s.len], s);
    return out;
}

test "a failed parse frees its arena" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: Allocator) !void {
            var document = try parseFromSlice(gpa, "a = [1, \"x\"]\nb = { c = 1_0.5 }\n[[t.u]]\nd = 1979-05-27\n", .{});
            document.deinit();
        }
    }.run, .{});
}
