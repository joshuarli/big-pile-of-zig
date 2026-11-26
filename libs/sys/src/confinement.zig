//! Confinement plan validation shared with XSH's `linux.run_confined`. The
//! plan admits only declared read paths, write paths and optional TCP; the
//! kernel applies it after the child is forked and before exec.

const std = @import("std");
const linux = @import("linux/landlock.zig");

pub const required_landlock_abi: u8 = 6;

pub const Plan = struct {
    read: []const []const u8,
    write: []const []const u8,
    tcp: bool = false,
    root: ?[]const u8 = null,
    cwd: ?[]const u8 = null,
};

pub const Error = error{
    UnsupportedPlatform,
    AbiTooOld,
    EmptyPath,
    RelativePath,
    DuplicatePath,
    SystemCallFailed,
};

pub fn validate(plan: Plan) Error!void {
    for (plan.read) |path| try validatePath(path);
    for (plan.write) |path| try validatePath(path);
    for (plan.read, 0..) |path, index| {
        for (plan.write) |other| {
            if (std.mem.eql(u8, path, other)) return error.DuplicatePath;
        }
        for (plan.read[0..index]) |other| {
            if (std.mem.eql(u8, path, other)) return error.DuplicatePath;
        }
    }
    for (plan.write, 0..) |path, index| {
        for (plan.write[0..index]) |other| {
            if (std.mem.eql(u8, path, other)) return error.DuplicatePath;
        }
    }
}

fn validatePath(path: []const u8) Error!void {
    if (path.len == 0) return error.EmptyPath;
    if (path[0] != '/') return error.RelativePath;
    if (std.mem.indexOfScalar(u8, path, 0) != null) return error.EmptyPath;
}

pub fn checkLandlockAbi(probe: anyerror!u8) Error!void {
    const abi = probe catch return error.SystemCallFailed;
    if (abi < required_landlock_abi) return error.AbiTooOld;
}

pub fn ruleset(plan: Plan) linux.Ruleset {
    return linux.ruleset(plan.read.len != 0, plan.write.len != 0, plan.tcp);
}
