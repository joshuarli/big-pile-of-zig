const std = @import("std");

pub const TestOption = enum { stop_on_refusal, keep_temp, fail_fast, nocapture, progress, events_jsonl, timeout, jobs, exact, exact_id, exact_ids_file, coverage, coverage_json, api, list, list_json, help, unknown, file };

pub fn testOption(arg: []const u8) TestOption {
    if (std.mem.eql(u8, arg, "--progress")) return .progress;
    if (std.mem.eql(u8, arg, "--stop-on-unsupported")) return .stop_on_refusal;
    if (std.mem.eql(u8, arg, "--keep-temp")) return .keep_temp;
    if (std.mem.eql(u8, arg, "--fail-fast")) return .fail_fast;
    if (std.mem.eql(u8, arg, "--nocapture")) return .nocapture;
    if (std.mem.eql(u8, arg, "--events-jsonl")) return .events_jsonl;
    if (std.mem.eql(u8, arg, "--timeout")) return .timeout;
    if (std.mem.eql(u8, arg, "--jobs") or std.mem.eql(u8, arg, "-j")) return .jobs;
    if (std.mem.eql(u8, arg, "--exact")) return .exact;
    if (std.mem.eql(u8, arg, "--exact-id")) return .exact_id;
    if (std.mem.eql(u8, arg, "--exact-ids-file")) return .exact_ids_file;
    if (std.mem.eql(u8, arg, "--cov")) return .coverage;
    if (std.mem.eql(u8, arg, "--cov-json")) return .coverage_json;
    if (std.mem.eql(u8, arg, "--api")) return .api;
    if (std.mem.eql(u8, arg, "--list")) return .list;
    if (std.mem.eql(u8, arg, "--list-json")) return .list_json;
    if (isHelp(arg)) return .help;
    return if (std.mem.startsWith(u8, arg, "-")) .unknown else .file;
}

fn isHelp(arg: []const u8) bool {
    return std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help");
}

/// Only a direct xsht test invocation with an actual coverage option gets
/// the private transport. Option values and arguments after -- are data.
pub fn coverageInvocation(args: anytype) bool {
    if (args.len < 2 or !std.mem.eql(u8, args[0], "test")) return false;
    var coverage = false;
    var index: usize = 1;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (std.mem.eql(u8, arg, "--")) break;
        switch (testOption(arg)) {
            .list, .list_json, .help, .unknown => return false,
            .coverage => coverage = true,
            .coverage_json => {
                index += 1;
                if (index == args.len) return false;
                coverage = true;
            },
            .exact_id, .exact_ids_file, .timeout, .jobs, .events_jsonl => {
                index += 1;
                if (index == args.len) return false;
            },
            else => {},
        }
    }
    return coverage;
}

test "private coverage route distinguishes options values and literal words" {
    const testing = std.testing;
    try testing.expect(coverageInvocation(&[_][]const u8{ "test", "--cov", "filter" }));
    try testing.expect(coverageInvocation(&[_][]const u8{ "test", "--cov-json", "--list", "filter" }));
    try testing.expect(coverageInvocation(&[_][]const u8{ "test", "-j", "1", "--cov", "--", "--list" }));
    for ([_][]const []const u8{
        &.{ "test", "--cov", "--list" },
        &.{ "test", "--cov", "--list-json" },
        &.{ "test", "--cov", "--help" },
        &.{ "test", "--cov", "--not-an-option" },
        &.{ "test", "--events-jsonl", "--cov" },
        &.{ "test", "--jobs", "--cov" },
        &.{ "test", "--exact-id", "--cov" },
        &.{ "test", "--exact-ids-file", "--cov" },
        &.{ "test", "--timeout", "--cov" },
        &.{ "test", "--", "--cov" },
        &.{ "test", "--cov-json" },
        &.{ "test", "--cov", "--events-jsonl" },
        &.{ "check", "--cov" },
    }) |args| try testing.expect(!coverageInvocation(args));
}
