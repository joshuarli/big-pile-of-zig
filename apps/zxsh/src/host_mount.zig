//! `linux.mount` and its options.

const std = @import("std");
const linux = std.os.linux;
const MS = linux.MS;

/// The flags and the free-form data that a list of mount options stands for.
/// mount(2) looks at the operation flags in a fixed order: a remount, a bind,
/// a move, a change of propagation, and a new mount last.
pub const Options = struct {
    flags: u32 = 0,
    propagation: u32 = 0,
    remount: bool = false,
    bind: bool = false,
    move: bool = false,
    recursive: bool = false,
    data: std.ArrayList([]const u8) = .empty,

    const names = std.StaticStringMap(u32).initComptime(.{
        .{ "", 0 },                       .{ "defaults", 0 },           .{ "rw", 0 },
        .{ "ro", MS.RDONLY },             .{ "nosuid", MS.NOSUID },     .{ "nodev", MS.NODEV },
        .{ "noexec", MS.NOEXEC },         .{ "sync", MS.SYNCHRONOUS },  .{ "dirsync", MS.DIRSYNC },
        .{ "mand", MS.MANDLOCK },         .{ "noatime", MS.NOATIME },   .{ "nodiratime", MS.NODIRATIME },
        .{ "silent", MS.SILENT },         .{ "posixacl", 1 << 16 },     .{ "relatime", MS.RELATIME },
        .{ "strictatime", MS.STRICTATIME },
    });
    const propagations = std.StaticStringMap(u32).initComptime(.{
        .{ "unbindable", MS.UNBINDABLE }, .{ "private", MS.PRIVATE }, .{ "slave", MS.SLAVE }, .{ "shared", MS.SHARED },
    });

    pub fn add(self: *Options, arena: std.mem.Allocator, option: []const u8) error{OutOfMemory}!void {
        if (names.get(option)) |flag| {
            self.flags |= flag;
        } else if (propagations.get(option)) |flag| {
            self.propagation |= flag;
        } else if (std.mem.eql(u8, option, "remount")) {
            self.remount = true;
        } else if (std.mem.eql(u8, option, "bind")) {
            self.bind = true;
        } else if (std.mem.eql(u8, option, "rbind")) {
            self.bind = true;
            self.recursive = true;
        } else if (std.mem.eql(u8, option, "move")) {
            self.move = true;
        } else if (std.mem.eql(u8, option, "rec")) {
            self.recursive = true;
        } else try self.data.append(arena, option);
    }
};

/// `data` ends without a NUL inside; null means that there is none.
pub fn mount(source: [:0]const u8, target: [:0]const u8, fstype: [:0]const u8, options: Options, data: ?[:0]const u8) linux.E {
    const recursive: u32 = if (options.recursive) MS.REC else 0;
    const empty: [:0]const u8 = "";
    const text = @intFromPtr((data orelse empty).ptr);
    return linux.errno(if (options.remount)
        linux.mount("", target, "", options.flags | MS.REMOUNT | if (options.bind) @as(u32, MS.BIND) else 0, text)
    else if (options.bind)
        linux.mount(source, target, "", MS.BIND | recursive, 0)
    else if (options.move)
        linux.mount(source, target, "", MS.MOVE, 0)
    else if (options.propagation != 0)
        linux.mount("", target, "", options.propagation | recursive, 0)
    else
        linux.mount(source, target, fstype, options.flags, if (data == null) 0 else text));
}
