const std = @import("std");

pub const Validity = enum { valid, unsupported, unclosed_class };

const Atom = struct { end: usize, quantifier: u8 };

fn atom(pattern: []const u8, start: usize) ?Atom {
    if (start >= pattern.len) return null;
    var end = start + 1;
    const c = pattern[start];
    if (c == '[') {
        while (end < pattern.len and pattern[end] != ']') : (end += 1) {}
        if (end == pattern.len or end == start + 1) return null;
        end += 1;
    } else if (c == '\\') {
        if (end >= pattern.len or std.mem.indexOfScalar(u8, "\\.[](){}*+?|^$-nrt", pattern[end]) == null) return null;
        end += 1;
    } else if (c >= 128) {
        const length = std.unicode.utf8ByteSequenceLength(c) catch return null;
        if (start + length > pattern.len or !std.unicode.utf8ValidateSlice(pattern[start .. start + length])) return null;
        end = start + length;
    } else if (std.mem.indexOfScalar(u8, "[]()|{}*+?^$", c) != null) return null;
    const quantifier: u8 = if (end < pattern.len and std.mem.indexOfScalar(u8, "*+?", pattern[end]) != null) pattern[end] else 0;
    return .{ .end = end + @intFromBool(quantifier != 0), .quantifier = quantifier };
}

pub fn validate(pattern: []const u8) Validity {
    const start: usize = @intFromBool(pattern.len != 0 and pattern[0] == '^');
    const end = pattern.len - @intFromBool(pattern.len > start and pattern[pattern.len - 1] == '$');
    const body = pattern[0..end];
    var i = start;
    while (i < body.len) {
        if (body[i] == '[') {
            const close = std.mem.indexOfScalarPos(u8, body, i + 1, ']') orelse return .unclosed_class;
            if (close == i + 1) return .unsupported;
            var j = i + 1;
            while (j < close) {
                const c = body[j];
                if (c >= 128 or std.mem.indexOfScalar(u8, "\\[]^-&~", c) != null) return .unsupported;
                if (j + 1 < close and body[j + 1] == '-') {
                    if (j + 2 >= close or body[j + 2] >= 128 or body[j + 2] < c or std.mem.indexOfScalar(u8, "\\[]^-&~", body[j + 2]) != null) return .unsupported;
                    j += 3;
                } else j += 1;
            }
        }
        const a = atom(body, i) orelse return .unsupported;
        i = a.end;
    }
    return .valid;
}

fn accepts(pattern: []const u8, start: usize, value: u21) bool {
    if (pattern[start] == '.') return value != '\n';
    if (pattern[start] == '\\') {
        const escaped: u21 = switch (pattern[start + 1]) { 'n' => '\n', 'r' => '\r', 't' => '\t', else => pattern[start + 1] };
        return escaped == value;
    }
    if (pattern[start] >= 128) {
        const length = std.unicode.utf8ByteSequenceLength(pattern[start]) catch unreachable;
        return (std.unicode.utf8Decode(pattern[start .. start + length]) catch unreachable) == value;
    }
    if (pattern[start] != '[') return pattern[start] == value;
    var i = start + 1;
    while (pattern[i] != ']') {
        const first = pattern[i];
        if (pattern[i + 1] == '-') {
            if (first <= value and value <= pattern[i + 2]) return true;
            i += 3;
        } else {
            if (first == value) return true;
            i += 1;
        }
    }
    return false;
}

pub fn matches(allocator: std.mem.Allocator, pattern: []const u8, input: []const u8) error{OutOfMemory}!bool {
    const anchored = pattern.len != 0 and pattern[0] == '^';
    const start: usize = @intFromBool(anchored);
    const end_anchored = pattern.len > start and pattern[pattern.len - 1] == '$';
    const end = pattern.len - @intFromBool(end_anchored);
    const body = pattern[0..end];
    var current = try allocator.alloc(bool, end + 1);
    defer allocator.free(current);
    var next = try allocator.alloc(bool, end + 1);
    defer allocator.free(next);
    @memset(current, false);
    current[start] = true;
    var chars = (std.unicode.Utf8View.init(input) catch unreachable).iterator();
    while (true) {
        const value = chars.nextCodepoint();
        if (!anchored) current[start] = true;
        var i = start;
        while (i < end) {
            const a = atom(body, i).?;
            if (current[i] and (a.quantifier == '*' or a.quantifier == '?')) current[a.end] = true;
            i = a.end;
        }
        if (current[end] and (!end_anchored or value == null)) return true;
        if (value == null) break;
        @memset(next, false);
        i = start;
        while (i < end) {
            const a = atom(body, i).?;
            if (current[i] and accepts(body, i, value.?)) {
                next[a.end] = true;
                if (a.quantifier == '*' or a.quantifier == '+') next[i] = true;
            }
            i = a.end;
        }
        const old = current;
        current = next;
        next = old;
    }
    return false;
}
