const std = @import("std");
const Output = @This();

allocator: std.mem.Allocator,
ordinary: *std.Io.Writer,
absent: bool,
pending: std.ArrayList(u8) = .empty,
interface: std.Io.Writer = .{ .vtable = &.{ .drain = drain, .flush = flush }, .buffer = &.{} },

pub fn deinit(self: *Output) void {
    self.pending.deinit(self.allocator);
    self.* = undefined;
}

fn drain(writer: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
    const self: *Output = @fieldParentPtr("interface", writer);
    for (data[0 .. data.len - 1]) |bytes| self.pending.appendSlice(self.allocator, bytes) catch return error.WriteFailed;
    for (0..splat) |_| self.pending.appendSlice(self.allocator, data[data.len - 1]) catch return error.WriteFailed;
    return std.Io.Writer.countSplat(data, splat);
}

fn flush(writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const self: *Output = @fieldParentPtr("interface", writer);
    defer self.pending.clearRetainingCapacity();
    if (self.absent) return;
    try self.ordinary.writeAll(self.pending.items);
    try self.ordinary.flush();
}

pub fn flushChecked(self: *Output) ?std.posix.E {
    defer self.pending.clearRetainingCapacity();
    if (self.absent and self.pending.items.len != 0) return .BADF;
    return writeDescriptor(1, self.pending.items);
}

/// Writes all of `bytes` to a standard stream, past anything buffered for it.
pub fn writeDescriptor(fd: std.c.fd_t, bytes: []const u8) ?std.posix.E {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const remaining = bytes[offset..];
        const written = std.c.write(fd, remaining.ptr, remaining.len);
        const errno = std.c.errno(written);
        switch (errno) {
            .SUCCESS => if (written == 0) return .IO else { offset += @intCast(written); },
            .INTR => continue,
            .AGAIN => {
                var pollfds = [_]std.posix.pollfd{.{ .fd = fd, .events = std.posix.POLL.OUT }};
                while (true) {
                    const status = std.c.poll(&pollfds, 1, -1);
                    const poll_error = std.c.errno(status);
                    if (poll_error == .INTR) continue;
                    if (poll_error != .SUCCESS) return poll_error;
                    break;
                }
            },
            else => return errno,
        }
    }
    return null;
}
