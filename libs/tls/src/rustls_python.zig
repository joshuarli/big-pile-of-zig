//! Resolve the locked Rustls Python 3.15 interpreter for TLS interop tests.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const testing = std.testing;

const lock_rel_path = "../../.github/tools.lock.json";
const cache_rel_prefix = "../../.work/tools/cpython";

const Asset = struct {
    name: []const u8,
    sha256: []const u8,
};

const LockEntry = struct {
    repository: []const u8,
    tag: []const u8,
    asset: Asset,
};

fn hostTriple() ?[]const u8 {
    return switch (builtin.os.tag) {
        .linux => switch (builtin.cpu.arch) {
            .x86_64 => "x86_64-unknown-linux-musl",
            .aarch64 => "aarch64-unknown-linux-musl",
            else => null,
        },
        .macos => switch (builtin.cpu.arch) {
            .aarch64 => "aarch64-apple-darwin",
            else => null,
        },
        else => null,
    };
}

fn readLockEntry(arena: std.mem.Allocator) ?LockEntry {
    const triple = hostTriple() orelse return null;
    const raw = Io.Dir.cwd().readFileAlloc(
        testing.io,
        lock_rel_path,
        arena,
        .limited(256 * 1024),
    ) catch return null;
    const parsed = std.json.parseFromSlice(
        std.json.Value,
        arena,
        raw,
        .{},
    ) catch return null;
    const root = switch (parsed.value) {
        .object => |obj| obj,
        else => return null,
    };
    const tools = switch (root.get("tools") orelse return null) {
        .object => |obj| obj,
        else => return null,
    };
    const cpython = switch (tools.get("cpython") orelse return null) {
        .object => |obj| obj,
        else => return null,
    };
    const repo = switch (cpython.get("repository") orelse return null) {
        .string => |s| s,
        else => return null,
    };
    const tag = switch (cpython.get("tag") orelse return null) {
        .string => |s| s,
        else => return null,
    };
    const assets = switch (cpython.get("assets") orelse return null) {
        .object => |obj| obj,
        else => return null,
    };
    const asset_obj = switch (assets.get(triple) orelse return null) {
        .object => |obj| obj,
        else => return null,
    };
    const name = switch (asset_obj.get("name") orelse return null) {
        .string => |s| s,
        else => return null,
    };
    const sha256 = switch (asset_obj.get("sha256") orelse return null) {
        .string => |s| s,
        else => return null,
    };
    return .{
        .repository = repo,
        .tag = tag,
        .asset = .{ .name = name, .sha256 = sha256 },
    };
}

fn isRustlsPython(exe: []const u8) bool {
    var child = std.process.spawn(testing.io, .{
        .argv = &.{
            exe,
            "-I",
            "-c",
            "import ssl, sys; sys.exit(0 if ssl.OPENSSL_VERSION.startswith('Rustls ') else 1)",
        },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    }) catch return false;
    const term = child.wait(testing.io) catch return false;
    return switch (term) {
        .exited => |code| code == 0,
        else => false,
    };
}

/// Resolve the Rustls Python 3.15 executable:
/// 1. `TLS_INTEROP_PYTHON` when set.
/// 2. Locked CPython from `.github/tools.lock.json` under `.work/tools/cpython/<sha256>/python3.15`.
/// 3. `python3.15` on `PATH` when its `ssl` module reports `Rustls `.
/// Otherwise logs a clear fetch instruction and returns `error.RustlsPythonNotFound`.
pub fn resolve(arena: std.mem.Allocator) ![]const u8 {
    if (testing.environ.getAlloc(arena, "TLS_INTEROP_PYTHON")) |env_path| {
        if (env_path.len > 0) return env_path;
    } else |err| switch (err) {
        error.EnvironmentVariableMissing => {},
        else => return err,
    }

    const entry = readLockEntry(arena);
    if (entry) |lock| {
        const cached = try std.fmt.allocPrint(
            arena,
            "{s}/{s}/python3.15",
            .{ cache_rel_prefix, lock.asset.sha256 },
        );
        if (Io.Dir.cwd().access(testing.io, cached, .{})) |_| {
            return cached;
        } else |_| {}
    }

    if (isRustlsPython("python3.15")) return "python3.15";

    if (entry) |lock| {
        std.debug.print(
            "tls interop: Rustls Python 3.15 not found " ++
                "(locked {s} sha256={s} from {s}@{s}).\n" ++
                "Run ./scripts/fetch-rustls-python.sh or set TLS_INTEROP_PYTHON.\n",
            .{ lock.asset.name, lock.asset.sha256, lock.repository, lock.tag },
        );
    } else {
        std.debug.print(
            "tls interop: Rustls Python 3.15 not found on PATH.\n" ++
                "Run ./scripts/fetch-rustls-python.sh or set TLS_INTEROP_PYTHON.\n",
            .{},
        );
    }
    return error.RustlsPythonNotFound;
}
