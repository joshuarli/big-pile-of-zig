const std = @import("std");
const zio = @import("zio");

fn slowTask() !void {
    try zio.sleep(.fromSeconds(30));
}

pub fn main(init: std.process.Init) !void {
    const rt = try zio.Runtime.init(init.gpa, .{});
    defer rt.deinit();

    var handle = try rt.spawn(slowTask, .{});
    handle.requestCancel();
    const result = handle.join();
    result catch |err| switch (err) {
        error.Canceled => {
            var out = zio.stdout().writer(&.{});
            try out.interface.writeAll("zio cancel: Canceled\n");
            try out.interface.flush();
            return;
        },
    };
    return error.CancellationNotObserved;
}
