//! String operations at the policies XSH 88c37ad uses. Each operation exposes
//! its policy as an explicit option instead of hiding it in a global default.

const std = @import("std");
const unicode = @import("unicode.zig");

pub const WidthUnit = enum {
    /// XSH `Str.wrap`: a column is one Unicode scalar value, including wide and
    /// combining scalars, never a terminal display cell.
    scalar_values,
    /// Byte columns, for byte-oriented protocols that must not decode text.
    bytes,
};

pub const WrapOptions = struct {
    width_unit: WidthUnit = .scalar_values,
};

pub const WrapError = error{NonPositiveWidth} || std.mem.Allocator.Error;

pub const WhitespaceSet = enum {
    /// XSH `Str.trim` and `Str.fields`: the Unicode White_Space property.
    unicode_white_space,
    /// ASCII whitespace only, matching XSH's pure-ASCII `Bytes.trim` fast path.
    ascii,
};

pub const TrimOptions = struct {
    whitespace: WhitespaceSet = .unicode_white_space,
};

pub const FieldsOptions = struct {
    whitespace: WhitespaceSet = .unicode_white_space,
};

pub const CaseMapping = enum {
    /// XSH `Str.lower` and `Str.upper`: full Unicode mapping, including
    /// expansions and the Final_Sigma rule.
    full_unicode,
    /// XSH `Bytes.lower` and `Bytes.upper`: ASCII only, other bytes untouched.
    ascii_only,
};

pub const CaseOptions = struct {
    mapping: CaseMapping = .full_unicode,
};

pub const InvalidUtf8 = enum {
    /// XSH `Bytes.utf8` and `Bytes as Str`: reject the first ill-formed byte.
    strict,
    /// XSH `Path.display`: replace each maximal ill-formed subpart with U+FFFD.
    lossy,
};

pub const Utf8Options = struct {
    invalid: InvalidUtf8 = .strict,
};

pub const Utf8Error = error{InvalidUtf8} || std.mem.Allocator.Error;

pub const Scalar = struct {
    cp: u21,
    len: usize,
};

pub fn scalarAt(bytes: []const u8, index: usize) Scalar {
    const first = bytes[index];
    const len = std.unicode.utf8ByteSequenceLength(first) catch return .{ .cp = first, .len = 1 };
    if (index + len > bytes.len) return .{ .cp = first, .len = 1 };
    // ziglint-ignore: Z011 -- std has no replacement
    const cp = std.unicode.utf8Decode(bytes[index .. index + len]) catch return .{ .cp = first, .len = 1 };
    return .{ .cp = cp, .len = len };
}

fn isWhitespace(cp: u21, set: WhitespaceSet) bool {
    return switch (set) {
        .unicode_white_space => unicode.isWhiteSpace(cp),
        .ascii => cp == ' ' or cp == '\t' or cp == '\n' or cp == '\r' or cp == 0x0b or cp == 0x0c,
    };
}

fn unitLength(scalar: Scalar, unit: WidthUnit) usize {
    return switch (unit) {
        .scalar_values => 1,
        .bytes => scalar.len,
    };
}

/// Wraps one input line's word into chunks of `width` units, appending each
/// chunk to the current output line with XSH's greedy space insertion.
fn appendChunks(
    word: []const u8,
    width: usize,
    options: WrapOptions,
    current: *std.ArrayList(u8),
    current_width: *usize,
    output: *std.ArrayList([]const u8),
    allocator: std.mem.Allocator,
) !void {
    var start: usize = 0;
    var chunk_width: usize = 0;
    var index: usize = 0;
    while (index < word.len) {
        const scalar = scalarAt(word, index);
        if (chunk_width >= width) {
            try flushChunk(width, word[start..index], chunk_width, current, current_width, output, allocator);
            start = index;
            chunk_width = 0;
        }
        chunk_width += unitLength(scalar, options.width_unit);
        index += scalar.len;
    }
    try flushChunk(width, word[start..], chunk_width, current, current_width, output, allocator);
}

fn appendLine(output: *std.ArrayList([]const u8), allocator: std.mem.Allocator, bytes: []const u8) !void {
    try output.ensureUnusedCapacity(allocator, 1);
    output.appendAssumeCapacity(try allocator.dupe(u8, bytes));
}

fn flushChunk(
    width: usize,
    chunk: []const u8,
    chunk_width: usize,
    current: *std.ArrayList(u8),
    current_width: *usize,
    output: *std.ArrayList([]const u8),
    allocator: std.mem.Allocator,
) !void {
    if (current.items.len == 0) {
        try current.appendSlice(allocator, chunk);
        current_width.* = chunk_width;
    } else if (current_width.* + 1 + chunk_width <= width) {
        try current.append(allocator, ' ');
        try current.appendSlice(allocator, chunk);
        current_width.* += 1 + chunk_width;
    } else {
        try appendLine(output, allocator, current.items);
        current.clearRetainingCapacity();
        try current.appendSlice(allocator, chunk);
        current_width.* = chunk_width;
    }
}

/// Greedy wrap matching XSH `Str.wrap`: width counts scalars, each input line
/// wraps independently, and a trailing newline contributes one empty line.
/// The caller frees each returned slice and the slice of slices.
pub fn wrap(
    allocator: std.mem.Allocator,
    text: []const u8,
    width: usize,
    options: WrapOptions,
) WrapError![][]const u8 {
    if (width == 0) return error.NonPositiveWidth;

    var lines: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (lines.items) |line| allocator.free(line);
        lines.deinit(allocator);
    }
    var current: std.ArrayList(u8) = .empty;
    defer current.deinit(allocator);
    var current_width: usize = 0;

    var line_start: usize = 0;
    while (line_start < text.len) {
        const newline = std.mem.findScalarPos(u8, text, line_start, '\n');
        const line_end = newline orelse text.len;
        var line = text[line_start..line_end];
        if (line.len > 0 and line[line.len - 1] == '\r') line = line[0 .. line.len - 1];

        var word_start: usize = 0;
        var index: usize = 0;
        while (index < line.len) {
            const scalar = scalarAt(line, index);
            if (isWhitespace(scalar.cp, .unicode_white_space)) {
                if (index > word_start) {
                    try appendChunks(
                        line[word_start..index],
                        width,
                        options,
                        &current,
                        &current_width,
                        &lines,
                        allocator,
                    );
                }
                index += scalar.len;
                word_start = index;
            } else {
                index += scalar.len;
            }
        }
        if (word_start < line.len) {
            try appendChunks(
                line[word_start..],
                width,
                options,
                &current,
                &current_width,
                &lines,
                allocator,
            );
        }
        try appendLine(&lines, allocator, current.items);
        current.clearRetainingCapacity();
        current_width = 0;

        if (newline == null) break;
        line_start = line_end + 1;
    }
    if (text.len > 0 and text[text.len - 1] == '\n') {
        try appendLine(&lines, allocator, "");
    }
    return lines.toOwnedSlice(allocator);
}

/// Returns the slice of `text` left after XSH's trim policy. The result borrows
/// `text` and stays valid as long as `text` does.
pub fn trim(text: []const u8, options: TrimOptions) []const u8 {
    var start: usize = 0;
    while (start < text.len) {
        const scalar = scalarAt(text, start);
        if (!isWhitespace(scalar.cp, options.whitespace)) break;
        start += scalar.len;
    }
    var end = text.len;
    while (end > start) {
        var scalar_start = end - 1;
        while (scalar_start > start and (text[scalar_start] & 0xc0) == 0x80) scalar_start -= 1;
        const scalar = scalarAt(text, scalar_start);
        if (scalar_start + scalar.len != end or !isWhitespace(scalar.cp, options.whitespace)) break;
        end = scalar_start;
    }
    return text[start..end];
}

/// Splits on whitespace runs when `delimiter` is empty, otherwise on literal
/// occurrences of `delimiter`, dropping empty fields in both cases. Each field
/// borrows `text` and stays valid as long as `text` does; the caller frees only
/// the returned slice of fields.
pub fn fields(
    allocator: std.mem.Allocator,
    text: []const u8,
    delimiter: []const u8,
    options: FieldsOptions,
) ![][]const u8 {
    var result: std.ArrayList([]const u8) = .empty;
    errdefer result.deinit(allocator);
    if (delimiter.len == 0) {
        var start: usize = 0;
        var index: usize = 0;
        while (index < text.len) {
            const scalar = scalarAt(text, index);
            if (isWhitespace(scalar.cp, options.whitespace)) {
                if (index > start) try result.append(allocator, text[start..index]);
                index += scalar.len;
                start = index;
            } else {
                index += scalar.len;
            }
        }
        if (start < text.len) try result.append(allocator, text[start..]);
    } else {
        var start: usize = 0;
        while (std.mem.findPos(u8, text, start, delimiter)) |at| {
            if (at > start) try result.append(allocator, text[start..at]);
            start = at + delimiter.len;
        }
        if (start < text.len) try result.append(allocator, text[start..]);
    }
    return result.toOwnedSlice(allocator);
}

fn encodeScalars(allocator: std.mem.Allocator, scalars: []const u21) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (scalars) |cp| {
        var buf: [4]u8 = undefined;
        const len = try std.unicode.utf8Encode(cp, &buf);
        try out.appendSlice(allocator, buf[0..len]);
    }
    return out.toOwnedSlice(allocator);
}

fn decodeScalars(allocator: std.mem.Allocator, text: []const u8) ![]u21 {
    var out: std.ArrayList(u21) = .empty;
    errdefer out.deinit(allocator);
    var index: usize = 0;
    while (index < text.len) {
        const scalar = scalarAt(text, index);
        try out.append(allocator, scalar.cp);
        index += scalar.len;
    }
    return out.toOwnedSlice(allocator);
}

/// Full Unicode lowercase with Final_Sigma, or ASCII-only lowercase that
/// preserves every other byte, including ill-formed ones. The caller frees the
/// result allocated from `allocator`.
pub fn lower(allocator: std.mem.Allocator, text: []const u8, options: CaseOptions) ![]u8 {
    switch (options.mapping) {
        .full_unicode => {
            const scalars = try decodeScalars(allocator, text);
            defer allocator.free(scalars);
            const mapped = try unicode.lower(allocator, scalars);
            defer allocator.free(mapped);
            return encodeScalars(allocator, mapped);
        },
        .ascii_only => {
            const out = try allocator.dupe(u8, text);
            for (out) |*byte| {
                if (byte.* >= 'A' and byte.* <= 'Z') byte.* += 'a' - 'A';
            }
            return out;
        },
    }
}

/// Full Unicode uppercase with expansions, or ASCII-only uppercase that
/// preserves every other byte, including ill-formed ones. The caller frees the
/// result allocated from `allocator`.
pub fn upper(allocator: std.mem.Allocator, text: []const u8, options: CaseOptions) ![]u8 {
    switch (options.mapping) {
        .full_unicode => {
            const scalars = try decodeScalars(allocator, text);
            defer allocator.free(scalars);
            const mapped = try unicode.upper(allocator, scalars);
            defer allocator.free(mapped);
            return encodeScalars(allocator, mapped);
        },
        .ascii_only => {
            const out = try allocator.dupe(u8, text);
            for (out) |*byte| {
                if (byte.* >= 'a' and byte.* <= 'z') byte.* -= 'a' - 'A';
            }
            return out;
        },
    }
}

fn sequenceLength(first: u8) ?usize {
    if (first < 0x80) return 1;
    if (first >= 0xc2 and first <= 0xdf) return 2;
    if (first >= 0xe0 and first <= 0xef) return 3;
    if (first >= 0xf0 and first <= 0xf4) return 4;
    return null;
}

fn validContinuation(first: u8, byte: u8, position: usize) bool {
    if (byte < 0x80 or byte > 0xbf) return false;
    if (position == 1) {
        if (first == 0xe0 and byte < 0xa0) return false;
        if (first == 0xed and byte > 0x9f) return false;
        if (first == 0xf0 and byte < 0x90) return false;
        if (first == 0xf4 and byte > 0x8f) return false;
    }
    return true;
}

/// Converts bytes to UTF-8 text under an explicit invalid-byte policy. Strict
/// returns `error.InvalidUtf8`; lossy replaces each maximal ill-formed subpart
/// with one U+FFFD, matching XSH's lossy display. The caller frees the result.
pub fn utf8Text(allocator: std.mem.Allocator, bytes: []const u8, options: Utf8Options) Utf8Error![]u8 {
    switch (options.invalid) {
        .strict => {
            if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
            return allocator.dupe(u8, bytes);
        },
        .lossy => {
            var out: std.ArrayList(u8) = .empty;
            errdefer out.deinit(allocator);
            var index: usize = 0;
            while (index < bytes.len) {
                const first = bytes[index];
                const length = sequenceLength(first) orelse {
                    try out.appendSlice(allocator, "\xef\xbf\xbd");
                    index += 1;
                    continue;
                };
                if (index + length > bytes.len) {
                    try out.appendSlice(allocator, "\xef\xbf\xbd");
                    break;
                }
                var position: usize = 1;
                while (position < length) : (position += 1) {
                    if (!validContinuation(first, bytes[index + position], position)) {
                        try out.appendSlice(allocator, "\xef\xbf\xbd");
                        index += position;
                        break;
                    }
                }
                if (position == length) {
                    try out.appendSlice(allocator, bytes[index .. index + length]);
                    index += length;
                }
            }
            return out.toOwnedSlice(allocator);
        },
    }
}
