const std = @import("std");

const Stdout = @This();

file: *std.Io.File.Writer,
broken: bool = false,
interface: std.Io.Writer = .{
    .vtable = &.{ .drain = drain, .flush = flush },
    .buffer = &.{},
},

fn drain(writer: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
    const self: *Stdout = @fieldParentPtr("interface", writer);
    if (!self.broken) {
        return self.file.interface.writeSplat(data, splat) catch {
            if ((self.file.err orelse return error.WriteFailed) != error.BrokenPipe) return error.WriteFailed;
            self.broken = true;
            return std.Io.Writer.countSplat(data, splat);
        };
    }
    return std.Io.Writer.countSplat(data, splat);
}

fn flush(writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const self: *Stdout = @fieldParentPtr("interface", writer);
    if (self.broken) return;
    self.file.interface.flush() catch {
        if ((self.file.err orelse return error.WriteFailed) != error.BrokenPipe) return error.WriteFailed;
        self.broken = true;
    };
}
