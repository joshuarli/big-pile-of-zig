//! The controlling terminal in raw mode, for the conformance suites only.
//! Adapted from libvaxis's `src/tty.zig`.

const std = @import("std");
const posix = std.posix;

const vaxis = @import("tui");

const Terminal = @This();

io: std.Io,
file: std.Io.File,
original: posix.termios,
file_writer: std.Io.File.Writer,

pub fn init(io: std.Io, buffer: []u8) !Terminal {
    const file = try std.Io.Dir.openFileAbsolute(io, "/dev/tty", .{ .mode = .read_write });
    errdefer file.close(io);

    const original = try posix.tcgetattr(file.handle);
    var raw = original;
    raw.iflag.IGNBRK = false;
    raw.iflag.BRKINT = false;
    raw.iflag.PARMRK = false;
    raw.iflag.ISTRIP = false;
    raw.iflag.INLCR = false;
    raw.iflag.IGNCR = false;
    raw.iflag.ICRNL = false;
    raw.iflag.IXON = false;
    raw.oflag.OPOST = false;
    raw.lflag.ECHO = false;
    raw.lflag.ECHONL = false;
    raw.lflag.ICANON = false;
    raw.lflag.ISIG = false;
    raw.lflag.IEXTEN = false;
    raw.cflag.CSIZE = .CS8;
    raw.cflag.PARENB = false;
    // Reads return nothing after 0.1 s without input. macOS poll doesn't
    // support terminals, so it can't time out reads.
    raw.cc[@backingInt(posix.V.MIN)] = 0;
    raw.cc[@backingInt(posix.V.TIME)] = 1;
    try posix.tcsetattr(file.handle, .FLUSH, raw);

    return .{
        .io = io,
        .file = file,
        .original = original,
        .file_writer = file.writerStreaming(io, buffer),
    };
}

pub fn deinit(self: *Terminal) void {
    posix.tcsetattr(self.file.handle, .FLUSH, self.original) catch |err|
        std.log.err("couldn't restore terminal: {t}", .{err});
    self.file.close(self.io);
}

pub fn writer(self: *Terminal) *std.Io.Writer {
    return &self.file_writer.interface;
}

/// Returns 0 when nothing arrives in 0.1 s.
pub fn read(self: *const Terminal, buf: []u8) !usize {
    return self.file.readStreaming(self.io, &.{buf}) catch |err| switch (err) {
        error.EndOfStream => 0,
        else => err,
    };
}

pub fn size(self: *const Terminal) !vaxis.Winsize {
    var winsize: posix.winsize = undefined;
    const rc = posix.system.ioctl(self.file.handle, posix.T.IOCGWINSZ, @intFromPtr(&winsize));
    return switch (posix.errno(rc)) {
        .SUCCESS => .{
            .rows = winsize.row,
            .cols = winsize.col,
            .x_pixel = winsize.xpixel,
            .y_pixel = winsize.ypixel,
        },
        else => |err| posix.unexpectedErrno(err),
    };
}
