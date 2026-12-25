//! Apply one unified diff to one file: `apply_patch <source> <patch> <output>`.
//!
//! The build compiles a patched copy, so a donor snapshot or a production
//! source stays as it is. There is no fuzz and no offset search. A hunk that
//! doesn't match its line numbers exactly fails the build, so a changed source
//! can't end up with a patch in the wrong place.
const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 4) std.process.fatal("usage: apply_patch <source> <patch> <output>", .{});
    const cwd = std.Io.Dir.cwd();
    const source = try cwd.readFileAlloc(init.io, args[1], arena, .limited(1 << 24));
    const patch = try cwd.readFileAlloc(init.io, args[2], arena, .limited(1 << 24));
    const patched = apply(arena, source, patch) catch |err|
        std.process.fatal("{s} does not apply to {s}: {t}", .{ args[2], args[1], err });
    try cwd.writeFile(init.io, .{ .sub_path = args[3], .data = patched });
}

const Error = error{ OutOfMemory, NoHunk, BadHunk, SourceMismatch };

/// Text before the first `--- ` line is the patch's description. After it, every
/// line must belong to the one file header or to a hunk.
pub fn apply(arena: std.mem.Allocator, source: []const u8, patch: []const u8) Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var source_lines = std.mem.splitScalar(u8, source, '\n');
    var patch_lines = std.mem.splitScalar(u8, patch, '\n');
    while (true) {
        const line = patch_lines.next() orelse return error.NoHunk;
        if (std.mem.startsWith(u8, line, "--- ")) break;
    }
    if (!std.mem.startsWith(u8, patch_lines.next() orelse "", "+++ ")) return error.BadHunk;

    var old_line: usize = 1;
    var new_line: usize = 1;
    var hunks: usize = 0;
    while (patch_lines.next()) |header| {
        // Only the end of the text after its last newline may be empty.
        if (header.len == 0 and patch_lines.peek() == null) break;
        if (!std.mem.startsWith(u8, header, "@@ -")) return error.BadHunk;
        hunks += 1;
        const old = try range(header["@@ -".len..]);
        const plus = std.mem.indexOf(u8, header, " +") orelse return error.BadHunk;
        const new = try range(header[plus + 2 ..]);
        if (old.start < old_line) return error.BadHunk;
        while (old_line < old.start) : (old_line += 1) {
            try appendLine(arena, &out, source_lines.next() orelse return error.SourceMismatch);
            new_line += 1;
        }
        if (new.start != new_line) return error.BadHunk;
        var old_left = old.count;
        var new_left = new.count;
        while (old_left != 0 or new_left != 0) {
            const line = patch_lines.next() orelse return error.BadHunk;
            if (line.len == 0) return error.BadHunk;
            const text = line[1..];
            const kept = line[0] == ' ';
            if (!kept and line[0] != '-' and line[0] != '+') return error.BadHunk;
            if (line[0] != '+') {
                if (old_left == 0) return error.BadHunk;
                old_left -= 1;
                old_line += 1;
                const current = source_lines.next() orelse return error.SourceMismatch;
                // The text after the last newline is no line that a patch can name.
                if (source_lines.peek() == null) return error.SourceMismatch;
                if (!std.mem.eql(u8, current, text)) return error.SourceMismatch;
            }
            if (line[0] != '-') {
                if (new_left == 0) return error.BadHunk;
                new_left -= 1;
                new_line += 1;
                try appendLine(arena, &out, text);
            }
        }
    }
    if (hunks == 0) return error.NoHunk;
    try out.appendSlice(arena, source_lines.rest());
    return out.items;
}

fn appendLine(arena: std.mem.Allocator, out: *std.ArrayList(u8), line: []const u8) Error!void {
    try out.appendSlice(arena, line);
    try out.append(arena, '\n');
}

const Range = struct { start: usize, count: usize };

/// `12,7` or `12`, up to the next space.
fn range(text: []const u8) Error!Range {
    const end = std.mem.indexOfScalar(u8, text, ' ') orelse return error.BadHunk;
    var parts = std.mem.splitScalar(u8, text[0..end], ',');
    const start = std.fmt.parseInt(usize, parts.first(), 10) catch return error.BadHunk;
    const count = if (parts.next()) |digits|
        std.fmt.parseInt(usize, digits, 10) catch return error.BadHunk
    else
        1;
    // A zero start or count names an insertion or an empty file.
    if (start == 0 or count == 0) return error.BadHunk;
    return .{ .start = start, .count = count };
}

test "a hunk replaces exactly the lines it names" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "a\nb\nc\nd\ne\nf\n";
    const patch =
        \\--- a/x
        \\+++ b/x
        \\@@ -2,2 +2,3 @@ context
        \\ b
        \\-c
        \\+C
        \\+C2
        \\@@ -5 +6 @@
        \\-e
        \\+E
        \\
    ;
    try std.testing.expectEqualStrings("a\nb\nC\nC2\nd\nE\nf\n", try apply(arena, source, patch));
    try std.testing.expectError(error.SourceMismatch, apply(arena, "a\na\nb\nc\nd\ne\nf\n", patch));
    try std.testing.expectError(error.SourceMismatch, apply(arena, "a\n", patch));
    try std.testing.expectError(error.NoHunk, apply(arena, source, "nothing to apply\n"));
    try std.testing.expectError(error.BadHunk, apply(arena, source, patch[0 .. patch.len - 4]));

    // Nothing in a patch may be skipped.
    const header = "--- a/x\n+++ b/x\n";
    for ([_][]const u8{
        header ++ "@@ -1 +1 @@\n-a\n+A\n-b\n", // a line that the header doesn't count
        header ++ "@@ -1 +1 @@\n-a\n+A\n@ -4 +4 @@\n-d\n+D\n", // a mistyped header
        header ++ "@@ -1 +7 @@\n-a\n+A\n", // a wrong place in the result
        header ++ "@@ -1 +1 @@\n-a\n+A\n" ++ header ++ "@@ -2 +2 @@\n-b\n+B\n", // a second file
        header ++ "\n@@ -1 +1 @@\n-a\n+A\n", // a blank line
        "@@ -1 +1 @@\n-a\n+A\n" ++ header ++ "@@ -2,1 +3 @@\n-b\n+B\n",
        "--- a/x\n@@ -1 +1 @@\n-a\n+A\n",
    }) |malformed| try std.testing.expectError(error.BadHunk, apply(arena, source, malformed));
    // A last line without a newline can't be patched, but it is kept.
    try std.testing.expectError(error.SourceMismatch, apply(arena, "a", header ++ "@@ -1 +1 @@\n-a\n+A\n"));
    try std.testing.expectEqualStrings("A\nb", try apply(arena, "a\nb", header ++ "@@ -1 +1 @@\n-a\n+A\n"));
}
