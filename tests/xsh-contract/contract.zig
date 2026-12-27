//! Loader for executable XSH behavior observations recorded by
//! `scripts/xsh-oracle.sh`. A case directory holds `case.zon` (origin and the
//! listed filesystem effects), `probe.xsh`, `inputs/`, and `expected.zon`.
//! All allocations belong to the allocator passed to the loader; free them by
//! deinitializing that allocator.

const std = @import("std");

pub const cases_dir = "tests/xsh-contract";

pub const CaseSpec = struct {
    origin: []const u8,
    effects: []const []const u8,
};

pub const RecordedEffect = struct {
    path: []const u8,
    content_hex: []const u8,
};

pub const Expected = struct {
    origin: []const u8,
    status: i32,
    stdout_hex: []const u8,
    stderr_hex: []const u8,
    effects: []const RecordedEffect,
};

pub const Observation = struct {
    status: i32,
    stdout: []u8,
    stderr: []u8,
    effects: []const DecodedEffect,
};

pub const DecodedEffect = struct {
    path: []const u8,
    content: []u8,
};

pub const Case = struct {
    lib: []const u8,
    name: []const u8,
    spec: CaseSpec,
    expected: Expected,
    observation: Observation,
};

fn readZon(comptime T: type, alloc: std.mem.Allocator, io: std.Io, path: []const u8) !T {
    const source = try std.Io.Dir.cwd().readFileAllocOptions(
        io,
        path,
        alloc,
        .limited(4 * 1024 * 1024),
        .@"1",
        0,
    );
    defer alloc.free(source);
    const terminated = try alloc.dupeSentinel(u8, source, 0);
    defer alloc.free(terminated);
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    return std.zon.parse.fromSlice(T, .{
        .gpa = alloc,
        .arena = alloc,
        .source = terminated,
        .diagnostics = &diagnostics,
    });
}

fn decodeHex(alloc: std.mem.Allocator, hex: []const u8) ![]u8 {
    if (hex.len % 2 != 0) return error.OddHexLength;
    const bytes = try alloc.alloc(u8, hex.len / 2);
    errdefer alloc.free(bytes);
    _ = try std.fmt.hexToBytes(bytes, hex);
    return bytes;
}

fn casePath(alloc: std.mem.Allocator, root: []const u8, lib: []const u8, name: []const u8) ![]u8 {
    return std.Io.Dir.path.join(alloc, &.{ root, cases_dir, lib, name });
}

/// Load one case. `root` is the repository root; pass "." when the test runs
/// from that root. Allocated content is owned by `alloc`; `Case.lib` and
/// `Case.name` alias the `lib` and `name` arguments and must outlive the case.
pub fn load(
    alloc: std.mem.Allocator,
    io: std.Io,
    root: []const u8,
    lib: []const u8,
    name: []const u8,
) !Case {
    const base = try casePath(alloc, root, lib, name);
    const spec_path = try std.Io.Dir.path.join(alloc, &.{ base, "case.zon" });
    const expected_path = try std.Io.Dir.path.join(alloc, &.{ base, "expected.zon" });
    const spec = try readZon(CaseSpec, alloc, io, spec_path);
    const expected = try readZon(Expected, alloc, io, expected_path);

    if (spec.origin.len == 0) return error.MissingOrigin;
    if (!std.mem.eql(u8, spec.origin, expected.origin)) return error.OriginMismatch;
    if (spec.effects.len != expected.effects.len) return error.EffectCountMismatch;
    for (spec.effects, expected.effects) |listed, recorded| {
        if (!std.mem.eql(u8, listed, recorded.path)) return error.EffectPathMismatch;
    }

    const effects = try alloc.alloc(DecodedEffect, expected.effects.len);
    var decoded_count: usize = 0;
    errdefer {
        for (effects[0..decoded_count]) |effect| alloc.free(effect.content);
        alloc.free(effects);
    }
    for (expected.effects, 0..) |recorded, index| {
        effects[index] = .{
            .path = recorded.path,
            .content = try decodeHex(alloc, recorded.content_hex),
        };
        decoded_count += 1;
    }
    return .{
        .lib = lib,
        .name = name,
        .spec = spec,
        .expected = expected,
        .observation = .{
            .status = expected.status,
            .stdout = try decodeHex(alloc, expected.stdout_hex),
            .stderr = try decodeHex(alloc, expected.stderr_hex),
            .effects = effects,
        },
    };
}

fn lessThan(_: void, a: Case, b: Case) bool {
    const by_lib = std.mem.order(u8, a.lib, b.lib);
    if (by_lib != .eq) return by_lib == .lt;
    return std.mem.order(u8, a.name, b.name) == .lt;
}

/// Load every `<lib>/<case>` directory under the repository's cases root,
/// sorted by library then case name.
pub fn loadAll(alloc: std.mem.Allocator, io: std.Io, root: []const u8) ![]Case {
    const cases_path = try std.Io.Dir.path.join(alloc, &.{ root, cases_dir });
    var cases_dir_handle = try std.Io.Dir.cwd().openDir(io, cases_path, .{ .iterate = true });
    defer cases_dir_handle.close(io);

    var cases: std.ArrayList(Case) = .empty;
    errdefer cases.deinit(alloc);
    var libs = cases_dir_handle.iterate();
    while (try libs.next(io)) |lib_entry| {
        if (lib_entry.kind != .directory) continue;
        var lib_dir = try cases_dir_handle.openDir(io, lib_entry.name, .{ .iterate = true });
        defer lib_dir.close(io);
        var entries = lib_dir.iterate();
        while (try entries.next(io)) |case_entry| {
            if (case_entry.kind != .directory) continue;
            const lib = try alloc.dupe(u8, lib_entry.name);
            const name = try alloc.dupe(u8, case_entry.name);
            try cases.append(alloc, try load(alloc, io, root, lib, name));
        }
    }
    std.mem.sort(Case, cases.items, {}, lessThan);
    return cases.toOwnedSlice(alloc);
}

/// Read an input file committed with a case.
pub fn readInput(
    alloc: std.mem.Allocator,
    io: std.Io,
    root: []const u8,
    lib: []const u8,
    name: []const u8,
    file: []const u8,
) ![]u8 {
    const base = try casePath(alloc, root, lib, name);
    const path = try std.Io.Dir.path.join(alloc, &.{ base, "inputs", file });
    return std.Io.Dir.cwd().readFileAllocOptions(
        io,
        path,
        alloc,
        .limited(16 * 1024 * 1024),
        .@"1",
        0,
    );
}
