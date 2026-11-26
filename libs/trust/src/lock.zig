//! A short critical-section lock for the job state and the Security table.
//!
//! Zig 0.17 has no standalone `std.Thread.Mutex`; `std.Io.Mutex` needs an
//! `Io` and a cancelable call. These sections never wait on I/O, so an atomic
//! spinlock keeps the job model independent of any runtime.

const std = @import("std");

pub const Lock = struct {
    taken: std.atomic.Value(bool) = .init(false),

    pub fn lock(self: *Lock) void {
        while (self.taken.swap(true, .acquire)) std.atomic.spinLoopHint();
    }

    pub fn unlock(self: *Lock) void {
        self.taken.store(false, .release);
    }
};
