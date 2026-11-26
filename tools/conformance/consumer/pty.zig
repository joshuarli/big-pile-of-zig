// Zig PTY consumer. Each case mirrors an XSH case under
// tests/conformance/cases/pty/, which is ported from XSH 88c37ad's
// tests/core_compat_extra/pty.rs. The conformance driver runs the same PTY
// scenario against this executable and against the pinned XSH binary.

const std = @import("std");
const builtin = @import("builtin");

comptime {
    if (builtin.os.tag != .linux and builtin.os.tag != .macos)
        @compileError("the PTY consumer supports macOS and Linux only");
}

extern "c" fn isatty(fd: c_int) c_int;
extern "c" fn ioctl(fd: c_int, request: c_ulong, ...) c_int;
extern "c" fn read(fd: c_int, buffer: [*]u8, count: usize) isize;

const winsize = extern struct { row: u16, col: u16, xpixel: u16, ypixel: u16 };
const tiocgwinsz: c_ulong = if (builtin.os.tag == .linux) 0x5413 else 0x40087468;

fn out(io: std.Io, bytes: []const u8) void {
    std.Io.File.stdout().writeStreamingAll(io, bytes) catch |err| {
        std.debug.print("pty: write: {s}\n", .{@errorName(err)});
        std.process.exit(3);
    };
}

fn line(io: std.Io, comptime format: []const u8, args: anytype) void {
    var buffer: [256]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, format, args) catch {
        std.debug.print("pty: format overflow\n", .{});
        std.process.exit(3);
    };
    out(io, text);
}

fn readLine(buffer: []u8) usize {
    var total: usize = 0;
    while (total < buffer.len) {
        const count = read(0, buffer[total..].ptr, buffer.len - total);
        if (count <= 0) break;
        total += @intCast(count);
        if (std.mem.indexOfScalar(u8, buffer[0..total], '\n') != null) break;
    }
    var length = total;
    while (length > 0 and (buffer[length - 1] == '\r' or buffer[length - 1] == '\n')) length -= 1;
    return length;
}

pub fn main(init: std.process.Init) void {
    const allocator = init.arena.allocator();
    const args = init.minimal.args.toSlice(allocator) catch {
        std.debug.print("pty: cannot read arguments\n", .{});
        std.process.exit(2);
    };
    if (args.len != 2) {
        std.debug.print("usage: pty <tty|dimensions|prompt|eot>\n", .{});
        std.process.exit(2);
    }
    const io = init.io;
    if (std.mem.eql(u8, args[1], "tty")) {
        line(io, "tty={s}\n", .{if (isatty(1) != 0) "true" else "false"});
        io.sleep(.fromMilliseconds(1000), .awake) catch |err| {
            std.debug.print("pty: sleep: {s}\n", .{@errorName(err)});
            std.process.exit(3);
        };
    } else if (std.mem.eql(u8, args[1], "dimensions")) {
        var iteration: usize = 0;
        while (iteration < 4) : (iteration += 1) {
            var size: winsize = undefined;
            if (ioctl(1, tiocgwinsz, &size) != 0) {
                out(io, "window-size failed\n");
                std.process.exit(3);
            }
            line(io, "{d} {d}\n", .{ size.row, size.col });
            io.sleep(.fromMilliseconds(200), .awake) catch |err| {
                std.debug.print("pty: sleep: {s}\n", .{@errorName(err)});
                std.process.exit(3);
            };
        }
    } else if (std.mem.eql(u8, args[1], "prompt")) {
        out(io, "Name: ");
        var input: [128]u8 = undefined;
        const length = readLine(&input);
        line(io, "hello {s}\n", .{input[0..length]});
        io.sleep(.fromMilliseconds(1000), .awake) catch |err| {
            std.debug.print("pty: sleep: {s}\n", .{@errorName(err)});
            std.process.exit(3);
        };
    } else if (std.mem.eql(u8, args[1], "eot")) {
        var input: [128]u8 = undefined;
        const length = readLine(&input);
        line(io, "read {d}\n", .{length});
        io.sleep(.fromMilliseconds(1000), .awake) catch |err| {
            std.debug.print("pty: sleep: {s}\n", .{@errorName(err)});
            std.process.exit(3);
        };
    } else {
        std.debug.print("pty: unknown case {s}\n", .{args[1]});
        std.process.exit(2);
    }
}
