const std = @import("std");
const Output = @This();

extern "c" fn strerror(c_int) [*:0]const u8;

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
    var offset: usize = 0;
    while (offset < self.pending.items.len) {
        const remaining = self.pending.items[offset..];
        const written = std.c.write(1, remaining.ptr, remaining.len);
        const errno = std.c.errno(written);
        switch (errno) {
            .SUCCESS => if (written == 0) return .IO else { offset += @intCast(written); },
            .INTR => continue,
            .AGAIN => {
                var pollfds = [_]std.posix.pollfd{.{ .fd = 1, .events = std.posix.POLL.OUT }};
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

pub fn errorMessage(allocator: std.mem.Allocator, errno: std.posix.E) std.mem.Allocator.Error![]const u8 {
    const number = @intFromEnum(errno);
    return std.fmt.allocPrint(allocator, "{s} (os error {d})", .{ std.mem.span(strerror(@intCast(number))), number });
}
