//! Terminal input parsing and cell rendering. The library reads and writes
//! nothing by itself: input arrives as bytes given to `Parser`, and output goes
//! to the caller's `std.Io.Writer`. The caller owns the terminal and its loop.

const std = @import("std");

pub const Cell = @import("Cell.zig");
pub const Color = Cell.Color;
pub const Segment = Cell.Segment;
pub const Style = Cell.Style;
pub const clipboard = @import("clipboard.zig");
pub const ctlseqs = @import("ctlseqs.zig");
pub const dispatch = @import("dispatch.zig").dispatch;
pub const Event = @import("event.zig").Event;
pub const GraphemeCache = @import("GraphemeCache.zig");
pub const graphics = @import("graphics.zig");
pub const gwidth = @import("gwidth.zig");
pub const Image = @import("Image.zig");
pub const AllocatingScreen = @import("InternalScreen.zig");
pub const Key = @import("Key.zig");
pub const Mouse = @import("Mouse.zig");
pub const Parser = @import("Parser.zig");
pub const Screen = @import("Screen.zig");
pub const unicode = @import("unicode.zig");
pub const Vaxis = @import("Vaxis.zig");
pub const Window = @import("Window.zig");
pub const PrintOptions = Window.PrintOptions;

/// The size of the terminal screen
pub const Winsize = struct {
    rows: u16,
    cols: u16,
    x_pixel: u16,
    y_pixel: u16,
};

/// Initialize a Vaxis application.
// ziglint-ignore: Z023 -- public parameter order
pub fn init(io: std.Io, alloc: std.mem.Allocator, env_map: *std.process.Environ.Map, opts: Vaxis.Options) !Vaxis {
    return Vaxis.init(io, alloc, env_map, opts);
}

test {
    std.testing.refAllDecls(@This());
    _ = @import("dispatch.zig");
}
