//! One CPIO member. Names and link targets borrow from the reader until its
//! next call, or from the caller while a writer takes the entry.
const std = @import("std");

/// What the member is.
pub const Kind = enum {
    file,
    directory,
    symlink,
    fifo,
    character_device,
    block_device,
    /// A socket or a type this reader does not classify.
    other,
};

/// The magic a member was written with.
pub const Format = enum {
    newc,
    /// CRC-newc: the header's check field is the byte sum of the payload.
    crc_newc,
};

pub const Device = struct { major: u32 = 0, minor: u32 = 0 };

pub const Entry = struct {
    /// Raw bytes, with no NUL terminator.
    name: []const u8,
    kind: Kind = .file,
    /// Permission bits, including set-user-ID, set-group-ID and sticky.
    mode: u32 = 0,
    inode: u32 = 0,
    uid: u32 = 0,
    gid: u32 = 0,
    nlink: u32 = 0,
    /// Whole seconds since the epoch, as stored in the header.
    mtime: u32 = 0,
    device: Device = .{},
    /// A character or block device's own numbers (rdevmajor, rdevminor).
    rdev: Device = .{},
    /// A symlink's target, read and checked with the header.
    link: []const u8 = "",
    /// The payload's length. On a reader, use `Reader.contents` to read it;
    /// on a writer, supply these bytes in `data`.
    size: u32 = 0,
    data: []const u8 = "",
    format: Format = .newc,
};

pub fn seconds(mtime: u32) std.Io.Timestamp {
    return .{ .nanoseconds = @as(i96, mtime) * std.time.ns_per_s };
}
