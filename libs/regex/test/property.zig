//! What the donor's property tests use of its `shakedown` that our port left
//! out. A property runs on a number of random cases, and under Zig's fuzzer
//! on the inputs that it makes.
const std = @import("std");
const shakedown = @import("shakedown");

pub const Source = shakedown.Source;

pub const gen = struct {
    /// A number from low to high, both included.
    pub inline fn intRange(source: *Source, comptime T: type, low: T, high: T) T {
        return low + @as(T, @intCast(source.integer(high - low)));
    }

    pub inline fn boolean(source: *Source) bool {
        return source.integer(1) == 1;
    }
};

pub const Case = struct {
    gpa: std.mem.Allocator,
    source: *Source,
    arena: std.mem.Allocator,
    notes: std.ArrayList(u8) = .empty,

    /// Describes the case, in case it fails.
    pub fn note(case: *Case, comptime format: []const u8, args: anytype) void {
        case.notes.print(case.arena, format ++ "\n", args) catch return;
    }
};

pub const Options = struct { cases: usize, seed: u64 };

/// Inline, as `std.testing.fuzz` is, to stay out of the coverage.
pub inline fn check(gpa: std.mem.Allocator, context: anytype, comptime property: fn (@TypeOf(context), *Case) anyerror!void, options: Options) !void {
    const Property = struct {
        fn one(allocator: std.mem.Allocator, value: @TypeOf(context), backend: Source.Backend) !void {
            var source: Source = try .init(allocator, backend);
            defer source.deinit();
            var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
            defer arena.deinit();
            var case: Case = .{ .gpa = allocator, .source = &source, .arena = arena.allocator() };
            errdefer std.debug.print("{s}", .{case.notes.items});
            try property(value, &case);
        }

        fn fuzzed(value: @TypeOf(context), smith: *std.testing.Smith) !void {
            try one(std.testing.allocator, value, .{ .smith = smith });
        }
    };
    if (!@import("builtin").fuzz) {
        // Some tests ask how often their cases reached something, and enough
        // of these do.
        const first = std.hash.int(options.seed);
        for (0..options.cases) |index| try Property.one(gpa, context, .{ .prng = first +% index });
    }
    try std.testing.fuzz(context, Property.fuzzed, .{});
}
