//! The loaded source of a program and the mapping from byte offsets to the
//! path, one-based line and Unicode-scalar column XSH diagnostics render.
//! A program's files share one text, each in its own range, so a span is a
//! plain offset pair whichever file it falls in.

const std = @import("std");

pub const Span = struct {
    start: u32,
    end: u32,

    pub fn join(a: Span, b: Span) Span {
        return .{ .start = @min(a.start, b.start), .end = @max(a.end, b.end) };
    }

    pub fn len(self: Span) u32 {
        return self.end - self.start;
    }
};

pub const Position = struct {
    line: u32,
    column: u32,
};

pub const File = struct {
    /// The path as diagnostics print it.
    path: []const u8,
    /// The file's range of the shared text.
    start: u32,
    end: u32,
    /// Index of the file's first line in `line_starts`.
    first_line: u32,
};

pub const Input = struct {
    path: []const u8,
    text: []const u8,
};

pub const Source = struct {
    /// The entry file's path exactly as the caller named it.
    path: []const u8,
    text: []const u8,
    /// Byte offset of the first byte of each line.
    line_starts: []const u32,
    files: []const File,

    /// A single file. The returned source borrows `text` and owns the line
    /// table, allocated with `gpa`.
    pub fn init(gpa: std.mem.Allocator, path: []const u8, text: []const u8) error{ OutOfMemory, SourceTooLarge }!Source {
        return initFiles(gpa, &.{.{ .path = path, .text = text }});
    }

    /// Several files laid out in order in one text, the first being the
    /// entry. A file that does not end in a line break gets one, so every
    /// file starts on a line of its own. Everything is allocated with `gpa`.
    pub fn initFiles(gpa: std.mem.Allocator, inputs: []const Input) error{ OutOfMemory, SourceTooLarge }!Source {
        var total: usize = 0;
        for (inputs) |input| total += input.text.len + 1;
        if (total > std.math.maxInt(u32) - 1) return error.SourceTooLarge;
        const files = try gpa.alloc(File, inputs.len);
        errdefer gpa.free(files);
        var text: std.ArrayList(u8) = .empty;
        errdefer text.deinit(gpa);
        var starts: std.ArrayList(u32) = .empty;
        errdefer starts.deinit(gpa);
        for (inputs, files) |input, *file| {
            const start: u32 = @intCast(text.items.len);
            try starts.append(gpa, start);
            file.* = .{ .path = input.path, .start = start, .end = start + @as(u32, @intCast(input.text.len)), .first_line = @intCast(starts.items.len - 1) };
            try text.appendSlice(gpa, input.text);
            for (input.text, 0..) |byte, i| {
                if (byte == '\n' and i + 1 < input.text.len) try starts.append(gpa, start + @as(u32, @intCast(i + 1)));
            }
            if (inputs.len > 1 and (input.text.len == 0 or input.text[input.text.len - 1] != '\n')) try text.append(gpa, '\n');
        }
        if (inputs.len == 1) {
            // A lone file keeps the line after its final break, as an empty
            // last line, the way positions have always been computed.
            const only = inputs[0].text;
            if (only.len != 0 and only[only.len - 1] == '\n') try starts.append(gpa, @intCast(only.len));
        }
        return .{
            .path = inputs[0].path,
            .text = try text.toOwnedSlice(gpa),
            .line_starts = try starts.toOwnedSlice(gpa),
            .files = files,
        };
    }

    pub fn deinit(self: *Source, gpa: std.mem.Allocator) void {
        gpa.free(self.line_starts);
        gpa.free(self.text);
        gpa.free(self.files);
        self.* = undefined;
    }

    /// The file a byte offset falls in; an offset at a file's end belongs
    /// to it.
    pub fn fileAt(self: Source, offset: u32) File {
        var i = self.files.len;
        while (i > 1) {
            i -= 1;
            if (self.files[i].start <= offset) return self.files[i];
        }
        return self.files[0];
    }

    pub fn pathAt(self: Source, offset: u32) []const u8 {
        return self.fileAt(offset).path;
    }

    pub fn lineIndex(self: Source, offset: u32) usize {
        var lo: usize = 0;
        var hi: usize = self.line_starts.len;
        while (hi - lo > 1) {
            const mid = lo + (hi - lo) / 2;
            if (self.line_starts[mid] <= offset) lo = mid else hi = mid;
        }
        return lo;
    }

    pub fn position(self: Source, offset: u32) Position {
        const index = self.lineIndex(offset);
        const start = self.line_starts[index];
        const column_end = if (offset > start and offset < self.text.len and self.text[offset] == '\n' and self.text[offset - 1] == '\r') offset - 1 else offset;
        return .{
            .line = @intCast(index - self.fileAt(offset).first_line + 1),
            .column = @intCast(scalarCount(self.text[start..column_end]) + 1),
        };
    }

    /// The text of a line without its terminator (`\n` or `\r\n`).
    pub fn lineText(self: Source, index: usize) []const u8 {
        const start = self.line_starts[index];
        var end: usize = if (index + 1 < self.line_starts.len) self.line_starts[index + 1] - 1 else self.text.len;
        if (index + 1 == self.line_starts.len and end > start and self.text[end - 1] == '\n') end -= 1;
        if (end > start and self.text[end - 1] == '\r') end -= 1;
        return self.text[start..end];
    }

    pub fn statementExtent(self: Source, span: Span) Span {
        const limit = self.fileAt(span.start).end;
        var end = span.end;
        while (end < limit and (self.text[end] == ' ' or self.text[end] == '\t' or self.text[end] == '\r')) end += 1;
        if (end < limit and (self.text[end] == '\n' or self.text[end] == ';')) end += 1;
        return .{ .start = span.start, .end = end };
    }

    pub fn slice(self: Source, span: Span) []const u8 {
        return self.text[span.start..span.end];
    }
};

pub fn scalarCount(bytes: []const u8) usize {
    var count: usize = 0;
    for (bytes) |byte| {
        if (byte & 0xC0 != 0x80) count += 1;
    }
    return count;
}

const Block = @Vector(std.simd.suggestVectorLength(u8) orelse 16, u8);
const block_len = @typeInfo(Block).vector.len;
const BlockMask = @Int(.unsigned, block_len);

/// A bit for each byte of the block that starts a scalar.
fn scalarStarts(bytes: *const [block_len]u8) BlockMask {
    const block: Block = bytes.*;
    return @bitCast((block & @as(Block, @splat(0xC0))) != @as(Block, @splat(0x80)));
}

/// The byte offset of scalar `index` of valid UTF-8, or the length when it has no such scalar.
/// Reads no further than that scalar's block.
pub fn scalarOffset(bytes: []const u8, index: usize) usize {
    var remaining = index;
    var offset: usize = 0;
    while (bytes.len - offset >= block_len) : (offset += block_len) {
        var starts = scalarStarts(bytes[offset..][0..block_len]);
        const count = @popCount(starts);
        if (count <= remaining) {
            remaining -= count;
            continue;
        }
        while (remaining != 0) : (remaining -= 1) starts &= starts - 1;
        return offset + @ctz(starts);
    }
    while (offset < bytes.len) : (offset += 1) {
        if (bytes[offset] & 0xC0 == 0x80) continue;
        if (remaining == 0) return offset;
        remaining -= 1;
    }
    return bytes.len;
}

/// The byte offset of the scalar with `count` scalars from it to the end of valid UTF-8, or 0 when
/// there are fewer.
pub fn scalarOffsetFromEnd(bytes: []const u8, count: usize) usize {
    if (count == 0) return bytes.len;
    var remaining = count;
    var offset = bytes.len;
    while (offset >= block_len) {
        offset -= block_len;
        var starts = scalarStarts(bytes[offset..][0..block_len]);
        const found = @popCount(starts);
        if (found < remaining) {
            remaining -= found;
            continue;
        }
        // The scalar has `remaining - 1` later starts in this block.
        for (0..found - remaining) |_| starts &= starts - 1;
        return offset + @ctz(starts);
    }
    while (offset != 0) {
        offset -= 1;
        if (bytes[offset] & 0xC0 == 0x80) continue;
        remaining -= 1;
        if (remaining == 0) return offset;
    }
    return 0;
}

test "scalar offsets agree with decoding from either end" {
    const pieces = [_][]const u8{ "a", "\n", "é", "漢", "🦎", "plain ascii text of some length", "éééééééééé" };
    var random_state: std.Random.DefaultPrng = .init(7);
    const random = random_state.random();
    var buffer: [512]u8 = undefined;
    var offsets: [buffer.len + 1]usize = undefined;
    for (0..400) |_| {
        const wanted = random.uintAtMost(usize, 200);
        var len: usize = 0;
        while (len < wanted) {
            const piece = pieces[random.uintLessThan(usize, pieces.len)];
            @memcpy(buffer[len..][0..piece.len], piece);
            len += piece.len;
        }
        const text = buffer[0..len];
        var count: usize = 0;
        var offset: usize = 0;
        while (offset < len) : (count += 1) {
            offsets[count] = offset;
            offset += try std.unicode.utf8ByteSequenceLength(text[offset]);
        }
        offsets[count] = len;
        for (offsets[0 .. count + 1], 0..) |expected, index| {
            try std.testing.expectEqual(expected, scalarOffset(text, index));
            try std.testing.expectEqual(expected, scalarOffsetFromEnd(text, count - index));
        }
        for ([_]usize{ count + 1, count + block_len, std.math.maxInt(usize) }) |beyond| {
            try std.testing.expectEqual(len, scalarOffset(text, beyond));
            try std.testing.expectEqual(0, scalarOffsetFromEnd(text, beyond));
        }
    }
}

pub fn invalidUtf8Offset(data: []const u8) usize {
    var index: usize = 0;
    while (index < data.len) {
        const length = std.unicode.utf8ByteSequenceLength(data[index]) catch return index;
        if (length > data.len - index) return index;
        _ = std.unicode.utf8Decode(data[index..][0..length]) catch return index;
        index += length;
    }
    unreachable;
}

pub fn lossyUtf8(allocator: std.mem.Allocator, bytes: []const u8) error{OutOfMemory}![]u8 {
    var output: std.ArrayList(u8) = .empty;
    errdefer output.deinit(allocator);
    var i: usize = 0;
    while (i < bytes.len) {
        const length = std.unicode.utf8ByteSequenceLength(bytes[i]) catch 1;
        const available = @min(length, bytes.len - i);
        if ((bytes[i] < 0x80 or (bytes[i] >= 0xc2 and bytes[i] <= 0xf4)) and
            available == length and (std.unicode.utf8Decode(bytes[i..][0..length]) catch null) != null) {
            try output.appendSlice(allocator, bytes[i..][0..length]);
            i += length;
            continue;
        }
        var consumed: usize = 1;
        while (bytes[i] >= 0xc2 and bytes[i] <= 0xf4 and consumed < available) : (consumed += 1) {
            const next = bytes[i + consumed];
            if (next < 0x80 or next > 0xbf) break;
            if (consumed == 1 and ((bytes[i] == 0xe0 and next < 0xa0) or (bytes[i] == 0xed and next >= 0xa0) or (bytes[i] == 0xf0 and next < 0x90) or (bytes[i] == 0xf4 and next >= 0x90))) break;
        }
        try output.appendSlice(allocator, "\xef\xbf\xbd");
        i += consumed;
    }
    return output.toOwnedSlice(allocator);
}
