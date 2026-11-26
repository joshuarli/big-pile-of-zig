const std = @import("std");
const json = @import("json");

const fixture_dir = "test/fixtures";

// A curated subset of Nicolas Seriot's JSONTestSuite. `y_` files must be
// accepted; `n_` files must be rejected; the included `i_` files are the ones
// where this strict reader's documented policy is to reject. Files are named
// after the case they came from, so a failure identifies its origin.
test "JSONTestSuite cases match strict expectations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, fixture_dir, .{ .iterate = true });
    defer dir.close(std.testing.io);

    var accepted: usize = 0;
    var rejected: usize = 0;
    var entries = dir.iterate();
    while (try entries.next(std.testing.io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".json")) continue;
        const source = try dir.readFileAllocOptions(std.testing.io, entry.name, gpa, .limited(8 * 1024 * 1024), .@"1", 0);
        const must_accept = std.mem.startsWith(u8, entry.name, "y_");
        var diagnostics: json.Diagnostics = .{};
        const result = json.parseToEvents(gpa, source, .{}, &diagnostics);
        if (must_accept) {
            var events = result catch |err| return err;
            defer events.deinit();
            accepted += 1;
        } else if (result) |rejected_events| {
            var events = rejected_events;
            events.deinit();
            return error.UnexpectedAccept;
        } else |err| {
            try std.testing.expect(err != error.OutOfMemory);
            try std.testing.expect(err != error.Io);
            rejected += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 62), accepted);
    try std.testing.expectEqual(@as(usize, 53), rejected);
}
