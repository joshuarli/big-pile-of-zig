const std = @import("std");
const type_corpus = @import("type_corpus.zig");

const usage = "usage: zxsh-type-corpus [TYPING_JSON]\n";
const max_corpus_bytes = 64 * 1024 * 1024;

pub fn main(init: std.process.Init) !u8 {
    const allocation = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, init.gpa);
    defer args.deinit();
    _ = args.skip();

    var path: ?[]const u8 = null;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            try std.Io.File.stdout().writeStreamingAll(init.io, usage);
            return 0;
        }
        if (path != null) {
            try std.Io.File.stderr().writeStreamingAll(init.io, usage);
            return 2;
        }
        path = arg;
    }

    const text = if (path) |corpus_path| std.Io.Dir.cwd().readFileAlloc(init.io, corpus_path, allocation, .limited(max_corpus_bytes)) catch |failure| {
        var buffer: [1024]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "zxsh-type-corpus: cannot read {s}: {s}\n", .{ corpus_path, @errorName(failure) }) catch "zxsh-type-corpus: cannot read corpus\n";
        try std.Io.File.stderr().writeStreamingAll(init.io, message);
        return 2;
    } else type_corpus.fixture;

    const out_buffer = try allocation.alloc(u8, 64 * 1024);
    var stdout = std.Io.File.stdout().writerStreaming(init.io, out_buffer);
    const outcome = try type_corpus.evaluateText(init.gpa, text, &stdout.interface);
    try stdout.interface.flush();
    return switch (outcome) {
        .summary => |summary| type_corpus.exitStatus(summary),
        .invalid => |invalid| invalid: {
            var err_buffer: [1024]u8 = undefined;
            const message = std.fmt.bufPrint(&err_buffer, "zxsh-type-corpus: invalid corpus line {d}: {s}\n", .{ invalid.line, invalid.detail }) catch "zxsh-type-corpus: invalid corpus\n";
            try std.Io.File.stderr().writeStreamingAll(init.io, message);
            break :invalid 2;
        },
    };
}
