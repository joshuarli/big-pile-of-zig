//! `shlex.quote` and `shlex.join`: XSH's POSIX shell word quoting.
const std = @import("std");

/// Appends `value` quoted as one shell word. `command_position` also quotes
/// a word containing `=`, which a shell would read as an assignment.
fn appendWord(output: *std.ArrayList(u8), gpa: std.mem.Allocator, value: []const u8, command_position: bool) error{OutOfMemory}!void {
    if (value.len == 0) return output.appendSlice(gpa, "''");
    for (value) |byte| {
        if (!isSafe(byte) or (command_position and byte == '=')) break;
    } else return output.appendSlice(gpa, value);
    try output.append(gpa, '\'');
    for (value) |byte| {
        if (byte == '\'') try output.appendSlice(gpa, "'\\''") else try output.append(gpa, byte);
    }
    try output.append(gpa, '\'');
}

pub fn quote(gpa: std.mem.Allocator, value: []const u8) error{OutOfMemory}![]u8 {
    var output: std.ArrayList(u8) = .empty;
    errdefer output.deinit(gpa);
    try appendWord(&output, gpa, value, false);
    return output.toOwnedSlice(gpa);
}

pub fn join(gpa: std.mem.Allocator, words: []const []const u8) error{OutOfMemory}![]u8 {
    var output: std.ArrayList(u8) = .empty;
    errdefer output.deinit(gpa);
    for (words, 0..) |word, index| {
        if (index != 0) try output.append(gpa, ' ');
        try appendWord(&output, gpa, word, true);
    }
    return output.toOwnedSlice(gpa);
}

fn isSafe(byte: u8) bool {
    return switch (byte) {
        'a'...'z', 'A'...'Z', '0'...'9', '_', '@', '%', '+', '=', ':', ',', '.', '/', '-' => true,
        else => false,
    };
}

test "quote and join follow XSH's safe byte set" {
    const gpa = std.testing.allocator;
    const quoted = try quote(gpa, "it's a=b");
    defer gpa.free(quoted);
    try std.testing.expectEqualStrings("'it'\\''s a=b'", quoted);
    const joined = try join(gpa, &.{ "a=b", "", "plain/x.y" });
    defer gpa.free(joined);
    try std.testing.expectEqualStrings("'a=b' '' plain/x.y", joined);
}
