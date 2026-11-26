//! POSIX and System V IPC argument validation used by XSH's
//! `linux.posix_semaphore_value`, `linux.posix_message_queue_messages` and
//! `linux.system_v_semaphore_element`. Validation happens before any resource
//! is opened: a name containing NUL must never address its prefix and an id
//! or index that does not fit `c_int` must never wrap.

const std = @import("std");

pub const invalid_argument = 22;

pub const Error = error{
    EmbeddedNul,
    OutOfRange,
    InvalidName,
};

pub fn validateName(name: []const u8) Error!void {
    if (name.len == 0 or name[0] != '/') return error.InvalidName;
    if (std.mem.indexOfScalar(u8, name, 0) != null) return error.EmbeddedNul;
}

pub fn validateSycl(id: i64, index: i64) Error!void {
    if (id < 0 or index < 0) return error.OutOfRange;
    if (id > std.math.maxInt(i32) or index > std.math.maxInt(i32)) return error.OutOfRange;
}

/// The errno a caller reports for a rejected argument, matching XSH's host
/// error for these calls.
pub fn errno(err: Error) i32 {
    return switch (err) {
        error.EmbeddedNul, error.OutOfRange, error.InvalidName => invalid_argument,
    };
}
