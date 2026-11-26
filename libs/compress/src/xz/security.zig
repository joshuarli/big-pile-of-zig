//! The two refusals this port adds on top of liblzma's container: a check
//! id xz reserves is refused in every member, and the bytes a stream
//! claims are held to one workspace bound that includes the dictionary
//! and the coder, filter and check state beside it.

const std = @import("std");
const format = @import("format.zig");

/// The coder's probabilities, the three filter states and the index
/// records, rounded up so one number covers every chain and check.
pub const coder_state_bytes: u64 = 64 * 1024;

/// The largest workspace a decoder or encoder claims by default: far
/// above xz's largest dictionary, still finite.
pub const default_max_workspace: u64 = 1 << 30;

/// What decoding one block claims: its dictionary, the coder's state and
/// the block check's stored bytes. The caller's output buffer is not
/// workspace; it is the dictionary's bytes as they are decoded.
pub fn workspace(dictionary: u32, check_bytes: usize) u64 {
    return @as(u64, dictionary) + coder_state_bytes + check_bytes;
}

/// Whether `check` is one this port can compute. liblzma can be asked to
/// skip an id it does not know; XSH asks it to tell the caller instead.
pub fn supported(check: format.Check) bool {
    return format.Hasher.writer(check) != null;
}

test "workspace includes the dictionary and the state beside it" {
    try std.testing.expectEqual(@as(u64, 4096 + 64 * 1024 + 8), workspace(4096, 8));
    try std.testing.expect(workspace(std.math.maxInt(u32), 0) > workspace(4096, 0));
}

test "only the four defined checks are supported" {
    try std.testing.expect(supported(.none));
    try std.testing.expect(supported(.crc32));
    try std.testing.expect(supported(.crc64));
    try std.testing.expect(supported(.sha256));
    try std.testing.expect(!supported(@fromBackingInt(0x05)));
    try std.testing.expect(!supported(@fromBackingInt(0x0f)));
}

const Compressor = @import("Compressor.zig");
const Decompressor = @import("Decompressor.zig");
const Diagnostic = @import("../lzma/Diagnostic.zig");

fn encode(gpa: std.mem.Allocator, options: Compressor.Options, plain: []const u8) ![]u8 {
    var c = try Compressor.init(gpa, options);
    defer c.deinit();
    const out = try gpa.alloc(u8, Compressor.bound(options, plain.len));
    const len = try c.compress(plain, out);
    return gpa.realloc(out, len);
}

/// The same stream with xz's reserved check id 0x05 in its header and
/// footer, and both fields' CRCs recomputed. Its check bytes stay eight.
fn reservedCheck(gpa: std.mem.Allocator, stream: []const u8) ![]u8 {
    const out = try gpa.dupe(u8, stream);
    out[7] = 0x05;
    std.mem.writeInt(u32, out[8..12], std.hash.Crc32.hash(out[6..8]), .little);
    const footer = out.len - 12;
    out[footer + 9] = 0x05;
    std.mem.writeInt(u32, out[footer..][0..4], std.hash.Crc32.hash(out[footer + 4 ..][0..6]), .little);
    return out;
}

fn decode(in: []const u8, out: []u8, options: Decompressor.Options, diag: *Diagnostic) Decompressor.Error!Decompressor.Result {
    var d: Decompressor = .init;
    return d.decompress(in, out, .{ .diagnostic = diag, .streams = options.streams, .max_workspace = options.max_workspace });
}

test "a reserved check fails in a lone member, in each of two, and after a good member" {
    const gpa = std.testing.allocator;
    const plain = "xz checks are named, not guessed";
    const options: Compressor.Options = .{ .lzma = .preset(0, false) };
    const good = try encode(gpa, options, plain);
    defer gpa.free(good);
    const bad = try reservedCheck(gpa, good);
    defer gpa.free(bad);
    const both = try std.mem.concat(gpa, u8, &.{ bad, bad });
    defer gpa.free(both);
    const mixed = try std.mem.concat(gpa, u8, &.{ good, bad });
    defer gpa.free(mixed);
    const out = try gpa.alloc(u8, plain.len * 4);
    defer gpa.free(out);

    var diag: Diagnostic = .{};
    try std.testing.expectError(error.InvalidStream, decode(bad, out, .{}, &diag));
    try std.testing.expectEqual(Diagnostic.Reason.unsupported_check, diag.reason);
    diag = .{};
    try std.testing.expectError(error.InvalidStream, decode(both, out, .{}, &diag));
    try std.testing.expectEqual(Diagnostic.Reason.unsupported_check, diag.reason);
    diag = .{};
    const first = try decode(mixed, out, .{ .streams = .one }, &diag);
    try std.testing.expectEqual(plain.len, first.out_len);
    var second: Diagnostic = .{};
    try std.testing.expectError(error.InvalidStream, decode(mixed[first.in_len..], out, .{}, &second));
    try std.testing.expectEqual(Diagnostic.Reason.unsupported_check, second.reason);
}

test "the workspace bound counts the dictionary and the state beside it" {
    const gpa = std.testing.allocator;
    const options: Compressor.Options = .{ .lzma = .preset(0, false) };
    const stream = try encode(gpa, options, "bounded workspace");
    defer gpa.free(stream);
    const out = try gpa.alloc(u8, 4096);
    defer gpa.free(out);
    const need = workspace(options.lzma.dictionary, options.check.size());
    var diag: Diagnostic = .{};
    try std.testing.expectError(error.WorkspaceExceeded, decode(stream, out, .{ .max_workspace = need - 1 }, &diag));
    try std.testing.expectEqual(Diagnostic.Reason.memory_limit, diag.reason);
    diag = .{};
    _ = try decode(stream, out, .{ .max_workspace = need }, &diag);

    var too_small: Compressor.Options = options;
    too_small.max_workspace = need - 1;
    try std.testing.expectError(error.WorkspaceExceeded, Compressor.init(gpa, too_small));
}
