const std = @import("std");
const Composer = @import("Composer.zig");
const schema = @import("schema.zig");
const merge = @import("merge.zig");
const encoding = @import("encoding.zig");
const documents = @import("documents.zig");
const Diagnostic = @import("Diagnostic.zig");

const Allocator = std.mem.Allocator;

pub const Error = error{
    Syntax,
    DuplicateKey,
    UnsupportedValue,
    Overflow,
    Limit,
    Io,
    WriteFailed,
    OutOfMemory,
};

pub const Kind = enum {
    syntax,
    encoding,
    duplicate_key,
    unsupported_value,
    overflow,
    limit,
    io,

    pub fn name(k: Kind) []const u8 {
        return switch (k) {
            .syntax => "Syntax",
            .encoding => "Encoding",
            .duplicate_key => "DuplicateKey",
            .unsupported_value => "UnsupportedValue",
            .overflow => "Overflow",
            .limit => "Limit",
            .io => "Io",
        };
    }
};

pub const Diagnostics = struct {
    kind: Kind = .syntax,
    message: []const u8 = "",
    line: usize = 0,
    column: usize = 0,
    offset: ?usize = null,
};

pub const Options = struct {
    max_input_bytes: usize = 64 * 1024 * 1024,
    max_alias_nodes: usize = 10_000,
    max_depth: usize = 128,
    max_items: usize = 1_000_000,
};

pub const Value = union(enum) {
    null,
    bool: bool,
    integer: i64,
    float: f64,
    bytes: []const u8,
    string: []const u8,
    sequence: []Value,
    mapping: []Pair,
    unsupported,

    pub const Pair = struct { key: []const u8, value: Value };

    pub fn get(v: Value, key: []const u8) ?Value {
        if (v != .mapping) return null;
        for (v.mapping) |pair| {
            if (std.mem.eql(u8, pair.key, key)) return pair.value;
        }
        return null;
    }
};

fn fail(d: *Diagnostics, kind: Kind, err: Error, message: []const u8, mark: Diagnostic.Mark) Error {
    d.* = .{ .kind = kind, .message = message, .line = mark.line, .column = mark.column, .offset = mark.offset };
    return err;
}

fn composerError(d: *Diagnostics, err: Composer.Error, diag: *const Diagnostic) Error {
    return switch (err) {
        error.DuplicateKey => fail(d, .duplicate_key, error.DuplicateKey, "duplicate key", diag.mark),
        error.DepthLimit => fail(d, .limit, error.Limit, "depth limit", diag.mark),
        error.SyntaxError, error.UndefinedAlias, error.NotInSchema, error.TagDirectiveLimit => fail(d, .syntax, error.Syntax, diag.message, diag.mark),
        error.OutOfMemory => error.OutOfMemory,
    };
}

fn checkTag(v: *const Builder, node: *const Node, diag: *const Diagnostic) Error!void {
    const tag = node.tag orelse return;
    if (std.mem.eql(u8, tag, binary_tag)) return;
    if (schema.core(tag) == null) {
        return fail(v.diag, .unsupported_value, error.UnsupportedValue, "custom YAML tags are not representable", diag.mark);
    }
}

const binary_tag = schema.core_prefix ++ "binary";

const Builder = struct {
    allocator: Allocator,
    options: Options,
    diag: *Diagnostics,
    alias_nodes: usize = 0,
    path: std.ArrayList(*const Node) = .empty,

    fn deinit(b: *Builder) void {
        b.path.deinit(b.allocator);
        b.* = undefined;
    }

    fn resolve(b: *Builder, node: *const Node, diag: *const Diagnostic) Error!*const Node {
        var n = node;
        while (n.data == .alias) {
            b.alias_nodes += 1;
            if (b.alias_nodes > b.options.max_alias_nodes) {
                return fail(b.diag, .limit, error.Limit, "alias expansion budget exceeded", diag.mark);
            }
            n = n.data.alias;
        }
        for (b.path.items) |p| {
            if (p == n) return fail(b.diag, .syntax, error.Syntax, "an alias makes a cycle", diag.mark);
        }
        return n;
    }

    fn build(b: *Builder, node: *const Node, depth: usize, diag: *const Diagnostic) Error!Value {
        if (depth > b.options.max_depth) {
            return fail(b.diag, .limit, error.Limit, "depth limit", diag.mark);
        }
        const n = try b.resolve(node, diag);
        try checkTag(b, n, diag);
        switch (n.data) {
            .scalar => |s| return b.scalar(n, s.value, diag),
            .sequence => {
                try b.path.append(b.allocator, n);
                defer _ = b.path.pop();
                const items = try b.allocator.alloc(Value, n.data.sequence.items.len);
                for (n.data.sequence.items, 0..) |item, i| {
                    items[i] = try b.build(item, depth + 1, diag);
                }
                return .{ .sequence = items };
            },
            .mapping => return b.mapping(n, depth, diag),
            .alias => unreachable,
        }
    }

    fn mapping(b: *Builder, n: *const Node, depth: usize, diag: *const Diagnostic) Error!Value {
        try b.path.append(b.allocator, n);
        defer _ = b.path.pop();
        var pairs: std.ArrayList(Value.Pair) = .empty;
        errdefer pairs.deinit(b.allocator);
        var keys: std.StringHashMapUnmanaged(void) = .empty;
        defer keys.deinit(b.allocator);

        for (n.data.mapping.pairs) |pair| {
            if (merge.isKey(pair.key)) continue;
            const key = try b.build(pair.key, depth + 1, diag);
            if (key != .string) {
                return fail(b.diag, .unsupported_value, error.UnsupportedValue, "a mapping key is not a string", diag.mark);
            }
            const entry = try keys.getOrPut(b.allocator, key.string);
            if (entry.found_existing) {
                const message = try std.fmt.allocPrint(b.allocator, "duplicate key `{s}`", .{key.string});
                return fail(b.diag, .duplicate_key, error.DuplicateKey, message, pair.key.start);
            }
            try pairs.append(b.allocator, .{ .key = key.string, .value = try b.build(pair.value, depth + 1, diag) });
        }
        for (n.data.mapping.pairs) |pair| {
            if (!merge.isKey(pair.key)) continue;
            const sources = try b.build(pair.value, depth + 1, diag);
            switch (sources) {
                .mapping => try b.mergeIn(sources.mapping, &pairs, &keys, diag),
                .sequence => |items| for (items) |item| {
                    if (item != .mapping) {
                        return fail(b.diag, .syntax, error.Syntax, "a merge key names something other than a mapping", diag.mark);
                    }
                    try b.mergeIn(item.mapping, &pairs, &keys, diag);
                },
                else => return fail(b.diag, .syntax, error.Syntax, "a merge key names something other than a mapping", diag.mark),
            }
        }
        return .{ .mapping = try pairs.toOwnedSlice(b.allocator) };
    }

    fn mergeIn(b: *Builder, incoming: []const Value.Pair, pairs: *std.ArrayList(Value.Pair), keys: *std.StringHashMapUnmanaged(void), diag: *const Diagnostic) Error!void {
        for (incoming) |pair| {
            const entry = try keys.getOrPut(b.allocator, pair.key);
            if (entry.found_existing) {
                return fail(b.diag, .duplicate_key, error.DuplicateKey, "a merge key conflicts with a mapping key", diag.mark);
            }
            try pairs.append(b.allocator, pair);
        }
    }

    fn scalar(b: *Builder, node: *const Node, text: []const u8, diag: *const Diagnostic) Error!Value {
        if (node.tag) |tag| {
            if (std.mem.eql(u8, tag, binary_tag)) return b.binary(text, diag);
        }
        switch (schema.core(node.tag orelse "") orelse .str) {
            .null => return .null,
            .bool => return .{ .bool = schema.Schema.core.boolean(text) orelse
                return fail(b.diag, .syntax, error.Syntax, "not a boolean", diag.mark) },
            .int => return .{ .integer = schema.Schema.core.int(i64, text) orelse
                return fail(b.diag, .overflow, error.Overflow, "integer out of range", diag.mark) },
            .float => return .{ .float = schema.Schema.core.float(text) orelse
                return fail(b.diag, .syntax, error.Syntax, "not a float", diag.mark) },
            .str, .seq, .map => return .{ .string = try b.allocator.dupe(u8, text) },
        }
    }

    fn binary(b: *Builder, text: []const u8, diag: *const Diagnostic) Error!Value {
        const size = std.base64.standard.Decoder.calcSizeForSlice(text) catch
            return fail(b.diag, .syntax, error.Syntax, "invalid base64", diag.mark);
        const out = try b.allocator.alloc(u8, size);
        std.base64.standard.Decoder.decode(out, text) catch
            return fail(b.diag, .syntax, error.Syntax, "invalid base64", diag.mark);
        return .{ .bytes = out };
    }
};

const Node = Composer.Node;

/// Decodes one YAML document under XSH's policies. All values the result
/// points at are allocated in `allocator` and survive until it is freed.
pub fn decode(allocator: Allocator, text: []const u8, options: Options, diag: *Diagnostics) Error!Value {
    diag.* = .{};
    if (text.len > options.max_input_bytes) {
        return fail(diag, .limit, error.Limit, "codec input exceeds 64 MiB", .{});
    }
    var composer_diag: Diagnostic = .{};
    const utf8 = encoding.toUtf8(allocator, text, &composer_diag) catch |err| switch (err) {
        error.InvalidEncoding => return fail(diag, .syntax, error.Syntax, composer_diag.message, composer_diag.mark),
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer if (utf8.ptr != text.ptr) allocator.free(utf8);

    var composer: Composer = .init(allocator, utf8, .{
        .schema = .core,
        .duplicate_keys = .keep,
        .max_depth = options.max_depth,
        .max_tag_directives = 64,
    });
    defer composer.deinit();

    const document = composer.next() catch |err| return composerError(diag, err, &composer.diagnostic);
    const doc = document orelse return .null;
    if (doc.version) |version| {
        if (version.major != 1 or version.minor != 2) {
            return fail(diag, .syntax, error.Syntax, "XSH reads YAML 1.2", doc.start);
        }
    }
    var builder: Builder = .{ .allocator = allocator, .options = options, .diag = diag };
    defer builder.deinit();
    const value = try builder.build(doc.root, 0, &composer_diag);
    if ((composer.next() catch |err| return composerError(diag, err, &composer.diagnostic)) != null) {
        return fail(diag, .syntax, error.Syntax, "a value is read from one document", doc.end);
    }
    return value;
}

/// One delivered sequence item: either a value or the XSH error kind that
/// stopped its document.
pub const Item = struct {
    index: usize,
    value: ?Value = null,
    kind: ?Kind = null,
};

/// A bounded, incremental reader of YAML documents. It holds at most one
/// document and its lookahead; a later malformed document is reported only
/// after earlier ones have been delivered.
pub const Stream = struct {
    arena: std.heap.ArenaAllocator,
    reader: *std.Io.Reader,
    options: Options,
    buffer: std.ArrayList(u8) = .empty,
    eof: bool = false,
    terminal: bool = false,
    index: usize = 0,
    diagnostic: Diagnostics = .{},
    offset: usize = 0,
    line: usize = 0,
    bytes_read: usize = 0,

    pub fn init(allocator: Allocator, reader: *std.Io.Reader, options: Options) Stream {
        return .{ .arena = .init(allocator), .reader = reader, .options = options };
    }

    pub fn deinit(s: *Stream) void {
        s.buffer.deinit(s.arena.child_allocator);
        s.arena.deinit();
        s.* = undefined;
    }

    /// Values and diagnostics remain live until the stream is closed.
    pub fn next(s: *Stream) Error!?Item {
        return s.nextAlloc(s.arena.allocator());
    }

    /// Allocates the item's value and diagnostic in the caller's document arena.
    pub fn nextAlloc(s: *Stream, document_arena: Allocator) Error!?Item {
        var frame_arena = std.heap.ArenaAllocator.init(s.arena.child_allocator);
        defer frame_arena.deinit();
        const scratch = frame_arena.allocator();
        while (true) {
            if (s.terminal) return null;
            if (s.eof and s.buffer.items.len == 0) return null;

            _ = frame_arena.reset(.retain_capacity);
            var cut: ?usize = if (s.buffer.items.len != 0) try findCut(scratch, s.buffer.items[0..lastBreak(s.buffer.items)]) else null;
            while (cut == null and !s.eof) {
                var chunk: [8192]u8 = undefined;
                const count = s.reader.readSliceShort(&chunk) catch return error.Io;
                if (count == 0) {
                    s.eof = true;
                    break;
                }
                s.bytes_read += count;
                if (s.bytes_read > 256 * 1024 * 1024) return error.Limit;
                if (s.buffer.items.len > s.options.max_input_bytes) return error.Limit;
                try s.buffer.appendSlice(s.arena.child_allocator, chunk[0..count]);
                cut = try findCut(scratch, s.buffer.items[0..lastBreak(s.buffer.items)]);
            }
            if (cut == null and s.eof) cut = try findCut(scratch, s.buffer.items);

            var text: []const u8 = undefined;
            if (cut) |end| {
                text = try scratch.dupe(u8, s.buffer.items[0..end]);
                const left = s.buffer.items.len - end;
                std.mem.copyForwards(u8, s.buffer.items[0..left], s.buffer.items[end..]);
                s.buffer.shrinkRetainingCapacity(left);
            } else {
                if (s.buffer.items.len == 0) return null;
                text = try scratch.dupe(u8, s.buffer.items);
                s.buffer.clearRetainingCapacity();
            }

            if (text.len > s.options.max_input_bytes) return error.Limit;
            if (invalidUtf8(text)) |offset| {
                s.index += 1;
                s.terminal = true;
                s.diagnostic = .{ .kind = .encoding, .message = "invalid UTF-8", .offset = s.offset + offset };
                return .{ .index = s.index, .kind = .encoding };
            }
            if (!documents.hasDocument(text)) {
                s.offset += text.len;
                s.line += std.mem.count(u8, text, "\n");
                if (s.eof and s.buffer.items.len == 0) return null;
                continue;
            }
            s.index += 1;
            if (s.index > s.options.max_items) {
                s.terminal = true;
                return .{ .index = s.index, .kind = .limit };
            }
            const value = decode(document_arena, text, s.options, &s.diagnostic) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Io => return error.Io,
                else => {
                    s.terminal = true;
                    if (s.diagnostic.offset) |offset| s.diagnostic.offset = s.offset + offset;
                    s.diagnostic.line += s.line + 1;
                    s.diagnostic.column += 1;
                    if (std.mem.eql(u8, s.diagnostic.message, "a flow sequence's entries need a ',' between them, and a ']' after")) {
                        s.diagnostic.message = "syntax error: did not find expected ',' or ']'";
                    }
                    return .{ .index = s.index, .kind = s.diagnostic.kind };
                },
            };
            s.offset += text.len;
            s.line += std.mem.count(u8, text, "\n");
            return .{ .index = s.index, .value = value };
        }
    }
};

fn invalidUtf8(text: []const u8) ?usize {
    var offset: usize = 0;
    while (offset < text.len) {
        const length = std.unicode.utf8ByteSequenceLength(text[offset]) catch return offset;
        if (length > text.len - offset) return offset;
        _ = std.unicode.utf8Decode(text[offset..][0..length]) catch return offset;
        offset += length;
    }
    return null;
}

fn findCut(allocator: Allocator, bytes: []const u8) Error!?usize {
    const found = try documents.cuts(allocator, bytes);
    defer allocator.free(found);
    if (found.len == 0) return null;
    return @intCast(found[0].offset);
}

fn lastBreak(bytes: []const u8) usize {
    var i = bytes.len;
    while (i > 0) {
        i -= 1;
        if (bytes[i] == '\n') return i + 1;
    }
    return 0;
}

fn hasControl(text: []const u8) bool {
    for (text) |c| if ((c < 0x20 and c != '\n' and c != '\t') or c == 0x7f) return true;
    return std.mem.indexOf(u8, text, "\xc2\x85") != null or
        std.mem.indexOf(u8, text, "\xe2\x80\xa8") != null or
        std.mem.indexOf(u8, text, "\xe2\x80\xa9") != null;
}

fn quoteNeeded(text: []const u8) bool {
    if (text.len == 0) return true;
    if (std.mem.eql(u8, text, "---") or std.mem.eql(u8, text, "...")) return true;
    if (hasControl(text)) return true;
    if (schema.yaml11Typed(text)) return true;
    if (std.mem.indexOfAny(u8, text, "\n\r\t") != null) return true;
    if (std.mem.indexOfScalar(u8, ",[]{}&*!|>%@`\"'#", text[0]) != null) return true;
    if (text[0] == ' ' or text[text.len - 1] == ' ') return true;
    if ((text[0] == '-' or text[0] == '?' or text[0] == ':') and (text.len == 1 or text[1] == ' ')) return true;
    if (std.mem.indexOf(u8, text, " #") != null) return true;
    for (text, 0..) |c, i| {
        if (c == ':' and (i + 1 == text.len or text[i + 1] == ' ')) return true;
    }
    return false;
}

fn writeString(w: *std.Io.Writer, text: []const u8) std.Io.Writer.Error!void {
    if (!quoteNeeded(text)) return w.writeAll(text);
    if (!hasControl(text) and std.mem.indexOfAny(u8, text, "\n\r\t") == null) {
        try w.writeByte('\'');
        for (text) |c| {
            try w.writeByte(c);
            if (c == '\'') try w.writeByte(c);
        }
        return w.writeByte('\'');
    }
    try w.writeByte('"');
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (c == 0xc2 and i + 1 < text.len and text[i + 1] == 0x85) {
            try w.writeAll("\\N");
            i += 1;
            continue;
        }
        if (c == 0xe2 and i + 2 < text.len and text[i + 1] == 0x80 and (text[i + 2] == 0xa8 or text[i + 2] == 0xa9)) {
            try w.writeAll(if (text[i + 2] == 0xa8) "\\L" else "\\P");
            i += 2;
            continue;
        }
        switch (c) {
            0 => try w.writeAll("\\0"),
            7 => try w.writeAll("\\a"),
            8 => try w.writeAll("\\b"),
            11 => try w.writeAll("\\v"),
            12 => try w.writeAll("\\f"),
            27 => try w.writeAll("\\e"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            else => if (c < 0x20 or c == 0x7f) {
                const hex = "0123456789abcdef";
                try w.writeAll("\\x");
                try w.writeByte(hex[c >> 4]);
                try w.writeByte(hex[c & 15]);
            } else try w.writeByte(c),
        }
    }
    try w.writeByte('"');
}

fn isCollection(v: Value) bool {
    return switch (v) {
        .mapping => |m| m.len != 0,
        .sequence => |s| s.len != 0,
        else => false,
    };
}

fn lessPair(_: void, a: Value.Pair, b: Value.Pair) bool {
    return std.mem.order(u8, a.key, b.key) == .lt;
}

fn writeIndent(w: *std.Io.Writer, indent: usize) std.Io.Writer.Error!void {
    var i: usize = 0;
    while (i < indent) : (i += 1) try w.writeByte(' ');
}

fn writeValue(allocator: Allocator, w: *std.Io.Writer, value: Value, indent: usize, depth: usize) Error!void {
    if (depth > 128) return error.Limit;
    switch (value) {
        .null => try w.writeAll("null"),
        .bool => |b| try w.writeAll(if (b) "true" else "false"),
        .integer => |i| try w.print("{d}", .{i}),
        .float => |f| {
            if (std.math.isNan(f)) return w.writeAll(".nan");
            if (std.math.isInf(f)) return w.writeAll(if (f > 0) ".inf" else "-.inf");
            var scientific: [64]u8 = undefined;
            const sci = std.fmt.bufPrint(&scientific, "{e}", .{f}) catch unreachable;
            const e = std.mem.indexOfScalar(u8, sci, 'e').?;
            const exponent = std.fmt.parseInt(i16, sci[e + 1 ..], 10) catch unreachable;
            if (exponent < -5 or exponent > 15) {
                const mantissa = sci[0..e];
                try w.print("{s}{s}e{s}{d}", .{ mantissa, if (std.mem.indexOfScalar(u8, mantissa, '.') == null) ".0" else "", if (exponent >= 0) "+" else "", exponent });
            } else {
                var fixed: [64]u8 = undefined;
                const decimal = std.fmt.bufPrint(&fixed, "{d}", .{f}) catch unreachable;
                try w.writeAll(decimal);
                if (std.mem.indexOfScalar(u8, decimal, '.') == null) try w.writeAll(".0");
            }
        },
        .bytes => |bytes| {
            try w.writeAll("!!binary ");
            const size = std.base64.standard.Encoder.calcSize(bytes.len);
            const buf = try allocator.alloc(u8, size);
            defer allocator.free(buf);
            try w.writeAll(std.base64.standard.Encoder.encode(buf, bytes));
        },
        .string => |s| {
            if (std.mem.indexOfScalar(u8, s, '\n') != null and !hasControl(s)) {
                var end = s.len;
                while (end > 0 and s[end - 1] == '\n') : (end -= 1) {}
                const trailing = s.len - end;
                try w.writeByte('|');
                if (end != 0 and s[0] == ' ') try w.writeByte('2');
                try w.writeAll(if (trailing == 0) "-" else if (trailing == 1 and end != 0) "" else "+");
                if (end != 0) {
                    var lines = std.mem.splitScalar(u8, s[0..end], '\n');
                    while (lines.next()) |line| {
                        try w.writeByte('\n');
                        if (line.len != 0) try writeIndent(w, @max(indent, 2));
                        try w.writeAll(line);
                    }
                }
                const extra = if (trailing == 0) 0 else if (end == 0) trailing else trailing - 1;
                for (0..extra) |_| try w.writeByte('\n');
            } else try writeString(w, s);
        },
        .unsupported => return error.UnsupportedValue,
        .sequence => |items| {
            if (items.len == 0) return w.writeAll("[]");
            for (items) |item| {
                try writeIndent(w, indent);
                try w.writeAll("- ");
                if (isCollection(item)) {
                    try w.writeByte('\n');
                    try writeValue(allocator, w, item, indent + 2, depth + 1);
                } else {
                    try writeValue(allocator, w, item, indent + 2, depth + 1);
                    try w.writeByte('\n');
                }
            }
        },
        .mapping => |pairs| {
            if (pairs.len == 0) return w.writeAll("{}");
            const sorted = try allocator.dupe(Value.Pair, pairs);
            defer allocator.free(sorted);
            std.mem.sort(Value.Pair, sorted, {}, lessPair);
            for (sorted) |pair| {
                try writeIndent(w, indent);
                try writeString(w, pair.key);
                try w.writeByte(':');
                if (isCollection(pair.value)) {
                    try w.writeByte('\n');
                    try writeValue(allocator, w, pair.value, indent + 2, depth + 1);
                } else {
                    try w.writeByte(' ');
                    try writeValue(allocator, w, pair.value, indent + 2, depth + 1);
                    try w.writeByte('\n');
                }
            }
        },
    }
}

/// Writes one XSH-shaped YAML document. Unsupported values fail rather than
/// losing information the interpreter would have preserved.
pub fn encode(allocator: Allocator, value: Value, writer: *std.Io.Writer) Error!void {
    try writeValue(allocator, writer, value, 0, 0);
    if (!isCollection(value)) try writer.writeByte('\n');
}

pub fn encodeAlloc(allocator: Allocator, value: Value) Error![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    encode(allocator, value, &out.writer) catch |err| return switch (err) {
        error.WriteFailed => error.OutOfMemory,
        else => err,
    };
    return out.toOwnedSlice();
}
