//! The tui module's escape sequences and scalar-width padding, as Rust XSH
//! defines them in stdlib/tui.xsh and src/modules/tui.rs.
const std = @import("std");

pub fn escape(name: []const u8) []const u8 {
    const table = [_]struct { []const u8, []const u8 }{
        .{ "reset", "\x1b[0m" },
        .{ "bold", "\x1b[1m" },
        .{ "dim", "\x1b[2m" },
        .{ "red", "\x1b[31m" },
        .{ "green", "\x1b[32m" },
        .{ "yellow", "\x1b[33m" },
        .{ "blue", "\x1b[34m" },
        .{ "magenta", "\x1b[35m" },
        .{ "cyan", "\x1b[36m" },
        .{ "white", "\x1b[37m" },
        .{ "gray", "\x1b[90m" },
        .{ "clear", "\x1b[2J" },
        .{ "home", "\x1b[H" },
        .{ "erase_line", "\x1b[2K" },
        .{ "hide_cursor", "\x1b[?25l" },
        .{ "show_cursor", "\x1b[?25h" },
    };
    for (table) |entry| if (std.mem.eql(u8, entry[0], name)) return entry[1];
    unreachable;
}

/// Scalars outside CSI sequences, not counting CR or LF.
fn visibleWidth(text: []const u8) usize {
    var width: usize = 0;
    var index: usize = 0;
    while (index < text.len) {
        const len = std.unicode.utf8ByteSequenceLength(text[index]) catch 1;
        const scalar = text[index..@min(text.len, index + len)];
        index += scalar.len;
        if (scalar.len == 1 and scalar[0] == 0x1b and index < text.len and text[index] == '[') {
            index += 1;
            while (index < text.len) {
                const inner_len = std.unicode.utf8ByteSequenceLength(text[index]) catch 1;
                const inner = text[index];
                index += inner_len;
                if (inner_len == 1 and inner >= '@' and inner <= '~') break;
            }
        } else if (!(scalar.len == 1 and (scalar[0] == '\r' or scalar[0] == '\n'))) {
            width += 1;
        }
    }
    return width;
}

pub fn pad(allocator: std.mem.Allocator, text: []const u8, width: i64, left: bool) error{OutOfMemory}![]u8 {
    const wanted: usize = std.math.cast(usize, @max(width, 0)) orelse std.math.maxInt(usize);
    const visible = visibleWidth(text);
    if (visible >= wanted) return allocator.dupe(u8, text);
    const spaces = wanted - visible;
    const out = try allocator.alloc(u8, text.len + spaces);
    if (left) {
        @memset(out[0..spaces], ' ');
        @memcpy(out[spaces..], text);
    } else {
        @memcpy(out[0..text.len], text);
        @memset(out[text.len..], ' ');
    }
    return out;
}
