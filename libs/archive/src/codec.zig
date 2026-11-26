const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Method = enum(u16) {
    stored = 0,
    deflate = 8,
    deflate64 = 9,
    bzip2 = 12,
    lzma = 14,
    zstd = 93,
    xz = 95,
    ppmd = 98,
    aes = 99,
    _,
};

pub const Coder = union(enum) {
    method: Method,
};

pub const DecodeError = error{
    UnsupportedMethod,
    LimitExceeded,
    Invalid,
    ReadFailed,
    OutOfMemory,
};

pub const Decoder = struct {
    gpa: Allocator,
    state: State,
    buffer: []align(4) u8 = &.{},

    const State = union(enum) {
        stored: *Io.Reader,
        deflate: std.compress.flate.Decompress,
    };

    pub const Options = struct {
        size: ?u64 = null,
    };

    pub fn init(d: *Decoder, gpa: Allocator, coder: Coder, input: *Io.Reader, options: Options) DecodeError!void {
        _ = options;
        d.* = .{ .gpa = gpa, .state = .{ .stored = input } };
        switch (coder.method) {
            .stored => {},
            .deflate => {
                d.buffer = gpa.alignedAlloc(u8, .@"4", std.compress.flate.max_window_len) catch return error.OutOfMemory;
                d.state = .{ .deflate = std.compress.flate.Decompress.init(input, .raw, d.buffer) };
            },
            else => return error.UnsupportedMethod,
        }
    }

    pub fn deinit(d: *Decoder) void {
        d.gpa.free(d.buffer);
        d.* = undefined;
    }

    pub fn reader(d: *Decoder) *Io.Reader {
        return switch (d.state) {
            .stored => |r| r,
            .deflate => |*decompress| &decompress.reader,
        };
    }

    pub const Failure = error{CorruptStream};

    pub fn failure(d: *const Decoder) ?Failure {
        return switch (d.state) {
            .stored => null,
            .deflate => |*decompress| if (decompress.err != null) error.CorruptStream else null,
        };
    }
};
