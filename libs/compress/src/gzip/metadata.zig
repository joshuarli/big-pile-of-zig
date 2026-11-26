//! gzip member header metadata (RFC 1952 §2.3.1): every field read and
//! written, with configurable limits and an explicit truncation report.
//!
//! The shape follows `pedronaugusto/warp`'s `src/gzip.zig` at 3e4b013: a
//! `Header` with the optional fields, a `Fields` sink whose caller-owned
//! buffers decide how much metadata is retained, and a `cut` flag that says
//! a field was longer than its buffer. Unlike warp, this module is a
//! whole-header parser (the streaming `Reader` keeps its byte-fed one) and
//! uses the module's own CRC-32 for FHCRC rather than warp's `aegis`
//! dependency.
//!
//! Format: docs/specs/rfc1952-gzip.txt §2.3, §2.3.1.

const std = @import("std");
const testing = std.testing;

const fastmem = @import("fastmem");
const flate = @import("../flate/root.zig");
const crc32 = @import("crc32.zig");
const decode = @import("decode.zig");
const encode = @import("encode.zig");
const common = @import("common.zig");
const readInt = common.readInt;
const writeInt = common.writeInt;

/// A member header. Writing one, the defaults are deterministic: no time and
/// an unknown operating system, as the rest of this package writes.
pub const Header = struct {
    /// FTEXT: the data is probably text (§2.3.1).
    text: bool = false,
    /// MTIME: modification time, seconds since the Unix epoch; 0 for none.
    mtime: u32 = 0,
    /// XFL: `null` lets the caller supply the level band; a value is written
    /// as-is (§2.3.1).
    xfl: ?u8 = null,
    /// OS: 255 is "unknown" (§2.3.1.2).
    os: u8 = 255,
    /// FEXTRA: the extra field's bytes (subfields included), at most 65,535.
    extra: ?[]const u8 = null,
    /// FNAME: the original name, without its terminating NUL.
    name: ?[]const u8 = null,
    /// FCOMMENT: a comment, without its terminating NUL.
    comment: ?[]const u8 = null,
    /// FHCRC: the header carries the low 16 bits of its own CRC-32 (§2.3.1).
    header_crc: bool = false,
};

/// A variable-length header field.
pub const Field = enum { extra, name, comment };

/// A metadata sink: the fixed fields, and the variable ones copied into
/// caller-owned buffers. A field longer than its buffer is cut to the buffer
/// and `cut` names it; the rest of the header is still parsed and skipped, so
/// decoding continues and the caller learns what was lost.
pub const Fields = struct {
    /// The fields read. `extra`, `name` and `comment` are slices of the
    /// buffers below, and null when the header has none.
    header: Header = .{},
    /// Where FEXTRA's bytes go.
    extra_buffer: []u8 = &.{},
    /// Where FNAME's bytes go.
    name_buffer: []u8 = &.{},
    /// Where FCOMMENT's bytes go.
    comment_buffer: []u8 = &.{},
    /// The first field that was longer than its buffer, if any.
    cut: ?Field = null,

    /// Append one piece of a field, keeping at most what its buffer holds.
    pub fn bytes(f: *Fields, field: Field, piece: []const u8) void {
        const buffer = switch (field) {
            .extra => f.extra_buffer,
            .name => f.name_buffer,
            .comment => f.comment_buffer,
        };
        const slot = switch (field) {
            .extra => &f.header.extra,
            .name => &f.header.name,
            .comment => &f.header.comment,
        };
        const kept = if (slot.*) |s| s.len else 0;
        const room = buffer.len - kept;
        const n = @min(piece.len, room);
        if (n > 0) {
            fastmem.copy(u8, buffer[kept..][0..n], piece[0..n]);
            slot.* = buffer[0 .. kept + n];
        } else if (slot.* == null) {
            // A present field with no buffer is an empty retained slice.
            slot.* = buffer[0..0];
        }
        if (n < piece.len and f.cut == null) f.cut = field;
    }
};

/// Parse failures: a bad magic/method/flags or header CRC, or an input that
/// ends before the header does.
pub const ParseError = error{
    InvalidHeader,
    Truncated,
    WrongHeaderChecksum,
};

/// A parsed header and the number of input bytes it took.
pub const Parsed = struct {
    fields: Fields,
    len: usize,
};

const flag_text: u8 = 0x01;
const flag_hcrc: u8 = 0x02;
const flag_extra: u8 = 0x04;
const flag_name: u8 = 0x08;
const flag_comment: u8 = 0x10;
const flag_reserved: u8 = 0xe0;

/// The bytes `writeHeader` writes for `header`, with `xfl` the level band.
/// Every optional field is written in §2.3's order and FHCRC, when set, is
/// the low 16 bits of the CRC-32 of every preceding header byte (§2.3.1).
/// The errors `writeHeader` reports: an output failure, an extra field over
/// 65,535 bytes, or a NUL inside a name or comment.
pub const WriteError = std.Io.Writer.Error || error{ HeaderTooLong, InvalidHeader };

/// Write `header` to `w` with `xfl` as XFL.
pub fn writeHeader(w: *std.Io.Writer, header: Header, xfl: u8) WriteError!void {
    if (header.extra) |extra| {
        if (extra.len > std.math.maxInt(u16)) return error.HeaderTooLong;
    }
    for ([_]?[]const u8{ header.name, header.comment }) |field| {
        if (field) |text| {
            if (std.mem.indexOfScalar(u8, text, 0) != null) return error.InvalidHeader;
        }
    }
    var fixed: [10]u8 = undefined;
    fixedPart(&fixed, header, xfl);
    var crc: u32 = crc32.crc32(0, &fixed);
    try w.writeAll(&fixed);
    if (header.extra) |extra| {
        var len: [2]u8 = undefined;
        writeInt(u16, &len, @intCast(extra.len));
        try w.writeAll(&len);
        try w.writeAll(extra);
        crc = crc32.crc32(crc, &len);
        crc = crc32.crc32(crc, extra);
    }
    for ([_]?[]const u8{ header.name, header.comment }) |field| if (field) |text| {
        try w.writeAll(text);
        try w.writeByte(0);
        crc = crc32.crc32(crc, text);
        crc = crc32.crc32(crc, &.{0});
    };
    if (header.header_crc) {
        var hcrc: [2]u8 = undefined;
        writeInt(u16, &hcrc, @truncate(crc));
        try w.writeAll(&hcrc);
    }
}

/// The length of the header `writeHeader` writes for `header`.
pub fn headerLen(header: Header) usize {
    var n: usize = 10;
    if (header.extra) |e| n += 2 + e.len;
    if (header.name) |s| n += s.len + 1;
    if (header.comment) |s| n += s.len + 1;
    if (header.header_crc) n += 2;
    return n;
}

/// The fixed ten bytes: magic, method, flags, MTIME, XFL, OS (§2.3.1).
pub fn fixedPart(out: *[10]u8, header: Header, xfl: u8) void {
    var flags: u8 = 0;
    if (header.text) flags |= flag_text;
    if (header.header_crc) flags |= flag_hcrc;
    if (header.extra != null) flags |= flag_extra;
    if (header.name != null) flags |= flag_name;
    if (header.comment != null) flags |= flag_comment;
    out[0..4].* = .{ 0x1f, 0x8b, 8, flags };
    writeInt(u32, out[4..8], header.mtime);
    out[8] = xfl;
    out[9] = header.os;
}

/// Parse one member header from the start of `in`. Variable fields are
/// copied into `fields`' buffers, which bound how much metadata is retained;
/// an overlong field is `Fields.cut` and the rest is skipped. `in` must hold
/// the whole header, including any FHCRC; a shorter input is `Truncated`.
pub fn parse(in: []const u8, fields: *Fields) ParseError!Parsed {
    if (in.len < 10) return error.Truncated;
    if (in[0] != 0x1f or in[1] != 0x8b or in[2] != 8) return error.InvalidHeader;
    const flags = in[3];
    if (flags & flag_reserved != 0) return error.InvalidHeader;

    var crc: u32 = crc32.crc32(0, in[0..10]);
    var cursor: usize = 10;

    fields.header = .{
        .text = flags & flag_text != 0,
        .mtime = readInt(u32, in[4..8]),
        .xfl = in[8],
        .os = in[9],
        .extra = null,
        .name = null,
        .comment = null,
        .header_crc = flags & flag_hcrc != 0,
    };

    if (flags & flag_extra != 0) {
        if (in.len - cursor < 2) return error.Truncated;
        const extra_len: usize = readInt(u16, in[cursor..][0..2]);
        crc = crc32.crc32(crc, in[cursor..][0..2]);
        cursor += 2;
        if (in.len - cursor < extra_len) return error.Truncated;
        fields.bytes(.extra, in[cursor..][0..extra_len]);
        crc = crc32.crc32(crc, in[cursor..][0..extra_len]);
        cursor += extra_len;
    }
    if (flags & flag_name != 0) {
        const end = std.mem.indexOfScalarPos(u8, in, cursor, 0) orelse return error.Truncated;
        fields.bytes(.name, in[cursor..end]);
        crc = crc32.crc32(crc, in[cursor .. end + 1]);
        cursor = end + 1;
    }
    if (flags & flag_comment != 0) {
        const end = std.mem.indexOfScalarPos(u8, in, cursor, 0) orelse return error.Truncated;
        fields.bytes(.comment, in[cursor..end]);
        crc = crc32.crc32(crc, in[cursor .. end + 1]);
        cursor = end + 1;
    }
    if (flags & flag_hcrc != 0) {
        if (in.len - cursor < 2) return error.Truncated;
        const wire = readInt(u16, in[cursor..][0..2]);
        if (wire != @as(u16, @truncate(crc))) return error.WrongHeaderChecksum;
        cursor += 2;
    }
    return .{ .fields = fields.*, .len = cursor };
}

/// Limits for a concatenated walk: the largest decoded output accepted from
/// one member, and the most metadata bytes retained for each field of a
/// member. `decodeAll` caps the caller's `Fields` buffers to these numbers
/// before parsing, so a field longer than its effective buffer is reported in
/// `Fields.cut` rather than kept whole or grown.
pub const Limits = struct {
    /// The per-member decoded-output workspace cap.
    max_member_output: usize = 64 * 1024 * 1024,
    /// Most FEXTRA bytes retained per member (the wire cap is 65,535).
    max_extra: usize = 512,
    /// Most FNAME bytes retained per member.
    max_name: usize = 512,
    /// Most FCOMMENT bytes retained per member.
    max_comment: usize = 512,
};

/// The extra failure names the metadata-aware one-shots add: a member whose
/// decoded output would exceed `Limits.max_member_output`, and a concatenated
/// input with more members than the caller supplied `Fields` for.
pub const ApiError = error{
    /// The caller's `target` cannot hold the bytes; distinct from a member
    /// exceeding the configured per-member workspace cap.
    BufferTooSmall,
    MemberTooLarge,
    TooManyMembers,
    MalformedMember,
    HeaderTooLong,
    WriteFailed,
    Truncated,
    InvalidHeader,
    WrongHeaderChecksum,
    WrongChecksum,
    WrongSize,
} || flate.decode.DecompressError;

/// Write one complete member with `header` into `target`: the full header
/// (every optional field and its FHCRC), flate's body at `options`' level,
/// then the trailer. `header.xfl` or the level band supplies XFL. Returns the
/// member's length.
///
/// Every insufficient-target failure is reported as `error.BufferTooSmall`,
/// whether the header writer, the body, or the trailer ran out of room; the
/// container driver uses the same single name (`src/internal/container.zig`).
/// A header field that cannot be written is `InvalidHeader` (a NUL in a name
/// or comment) or `HeaderTooLong` (EXTRA over 65,535 bytes). On any failure
/// `target` holds an unspecified partial member.
pub fn compressWithHeader(
    source: []const u8,
    target: []u8,
    header: Header,
    options: encode.Options,
) ApiError!usize {
    var stream: std.Io.Writer = .fixed(target);
    writeHeader(&stream, header, header.xfl orelse encode.xflFor(options.level)) catch |err| switch (err) {
        error.WriteFailed => return error.BufferTooSmall,
        else => return err,
    };
    const header_len = stream.buffered().len;
    const body_len = flate.encode.compress(source, target[header_len..], .{
        .level = options.level,
        .strategy = options.strategy,
    }) catch return error.BufferTooSmall;
    const trailer_at = header_len + body_len;
    if (target.len - trailer_at < encode.trailer_len) return error.BufferTooSmall;
    var checksum: crc32.Checksum = .init;
    checksum.fold(source);
    encode.writeTrailer(target[trailer_at..][0..encode.trailer_len], checksum.final(), checksum.len);
    return trailer_at + encode.trailer_len;
}

/// Decode one member whose header metadata is retained in `fields`, returning
/// the number of decoded bytes. The buffers in `fields` bound what metadata
/// is kept; an overlong field is reported in `fields.cut` and the rest of the
/// member decodes normally.
pub fn decompressWithFields(
    source: []const u8,
    target: []u8,
    fields: *Fields,
) ApiError!usize {
    const parsed = try parse(source, fields);
    if (source.len - parsed.len < encode.trailer_len) return error.Truncated;
    const body = source[parsed.len .. source.len - encode.trailer_len];
    const decoded = try flate.decode.decompress(body, target, null);
    const trailer: *const [encode.trailer_len]u8 = @ptrCast(source[source.len - encode.trailer_len ..].ptr);
    var checksum: crc32.Checksum = .init;
    checksum.fold(target[0..decoded]);
    try decode.checkTrailer(trailer, checksum.final(), checksum.len);
    return decoded;
}

/// Decode every member of a concatenated gzip stream in order, writing their
/// decoded bytes consecutively into `target`. Each member's header metadata is
/// retained in the matching `fields[i]`, capped by `limits.max_extra`,
/// `max_name` and `max_comment`; an overlong field is reported in `Fields.cut`.
///
/// Success returns the total decoded length and fills `fields[0..members]`.
/// Failure is not transactional: bytes already written by completed members
/// remain in `target[0..]`, and the failing member may have written a partial
/// prefix at or beyond that point. Only a returned length gives a valid
/// prefix; inspect no output prefix after an error. `fields[0..member]` hold
/// the completed members' metadata, and `fields[member]` holds the failing
/// member's parsed header (possibly partial) unless the failure was
/// `TooManyMembers`, which is detected before its header is parsed.
///
/// `error.MemberTooLarge` means a member's output exceeded the per-member
/// cap; `error.BufferTooSmall` means `target` ran out first. A malformed body
/// is the coarse `error.MalformedMember`; use `decompressWithFields` for the
/// specific header, body or trailer error.
pub fn decodeAll(
    input: []const u8,
    target: []u8,
    limits: Limits,
    fields: []Fields,
) ApiError!usize {
    const gzip_reader = @import("Reader.zig");
    var source: std.Io.Reader = .fixed(input);
    var produced: usize = 0;
    var member: usize = 0;
    while (true) {
        _ = source.peekByte() catch |err| switch (err) {
            error.EndOfStream => return produced,
            else => return error.MalformedMember,
        };
        if (member == fields.len) return error.TooManyMembers;

        // Parse the header from the input's buffered bytes without consuming
        // them: `streamMember` reads the same bytes again. A fixed reader keeps
        // its whole tail buffered, so filling one more byte makes progress for
        // any header still incomplete. Each attempt restarts the sink so a
        // partial parse cannot append a field twice.
        // Cap each caller buffer to the configured retention limit before the
        // first parse attempt; the bounded slice is reused on every retry.
        const name_buffer = fields[member].name_buffer[0..@min(fields[member].name_buffer.len, limits.max_name)];
        const extra_buffer = fields[member].extra_buffer[0..@min(fields[member].extra_buffer.len, limits.max_extra)];
        const comment_buffer = fields[member].comment_buffer[0..@min(fields[member].comment_buffer.len, limits.max_comment)];
        while (true) {
            fields[member] = .{
                .name_buffer = name_buffer,
                .extra_buffer = extra_buffer,
                .comment_buffer = comment_buffer,
            };
            const buffered = source.buffer[source.seek..source.end];
            if (parse(buffered, &fields[member])) |_| break else |err| switch (err) {
                error.Truncated => {
                    const before = buffered.len;
                    source.fill(1) catch return error.MalformedMember;
                    if (source.end - source.seek == before) return error.Truncated;
                },
                else => return error.InvalidHeader,
            }
        }

        // One member at a time, bounded by both the remaining target and the
        // per-member workspace cap. `WriteFailed` alone cannot tell which one
        // bound: compare them at the failure, so a small target is never
        // misreported as a member exceeding its workspace.
        const remaining = target.len - produced;
        const cap = @min(remaining, limits.max_member_output);
        var output: std.Io.Writer = .fixed(target[produced..][0..cap]);
        _ = gzip_reader.streamMember(&source, &output) catch |err| switch (err) {
            error.WriteFailed => return if (remaining <= limits.max_member_output)
                error.BufferTooSmall
            else
                error.MemberTooLarge,
            error.ReadFailed => return error.MalformedMember,
        };
        produced += output.end;
        member += 1;
    }
}

test "metadata: every field round-trips and FHCRC verifies" {
    const header: Header = .{
        .text = true,
        .mtime = 0x6600_0001,
        .xfl = 2,
        .os = 3,
        .extra = "AB\x02\x00hi",
        .name = "notes.txt",
        .comment = "a comment",
        .header_crc = true,
    };
    var wire: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&wire);
    try writeHeader(&w, header, header.xfl.?);
    const bytes = w.buffered();
    try testing.expectEqual(headerLen(header), bytes.len);

    var name_buffer: [32]u8 = undefined;
    var extra_buffer: [32]u8 = undefined;
    var comment_buffer: [32]u8 = undefined;
    var fields: Fields = .{
        .name_buffer = &name_buffer,
        .extra_buffer = &extra_buffer,
        .comment_buffer = &comment_buffer,
    };
    const parsed = try parse(bytes, &fields);
    try testing.expectEqual(bytes.len, parsed.len);
    try testing.expectEqual(header.mtime, parsed.fields.header.mtime);
    try testing.expectEqualStrings("notes.txt", parsed.fields.header.name.?);
    try testing.expectEqualStrings("a comment", parsed.fields.header.comment.?);
    try testing.expectEqualStrings("AB\x02\x00hi", parsed.fields.header.extra.?);
    try testing.expectEqual(@as(?Field, null), parsed.fields.cut);
}

test "metadata: an overlong field is cut and reported" {
    const header: Header = .{ .name = "a-name-longer-than-its-buffer" };
    var wire: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&wire);
    try writeHeader(&w, header, 0);
    const bytes = w.buffered();

    var name_buffer: [4]u8 = undefined;
    var fields: Fields = .{ .name_buffer = &name_buffer };
    const parsed = try parse(bytes, &fields);
    try testing.expectEqual(Field.name, parsed.fields.cut.?);
    try testing.expectEqualStrings("a-na", parsed.fields.header.name.?);
    try testing.expectEqual(bytes.len, parsed.len);
}

test "metadata: a bad header CRC is rejected" {
    const header: Header = .{ .name = "x", .header_crc = true };
    var wire: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&wire);
    try writeHeader(&w, header, 0);
    const bytes = w.buffered();
    wire[bytes.len - 1] ^= 1;
    var fields: Fields = .{};
    try testing.expectError(error.WrongHeaderChecksum, parse(bytes, &fields));
}

test "metadata: one-shot encode and decode retain metadata at every level" {
    const source = "a header-aware member with a name";
    var name_buffer: [64]u8 = undefined;
    for (0..10) |number| {
        const header: Header = .{
            .mtime = 0x6600_0000 + @as(u32, @intCast(number)),
            .name = "meta.txt",
            .header_crc = true,
        };
        var member: [512]u8 = undefined;
        const level = encode.Level.fromInt(@intCast(number)).?;
        const member_len = try compressWithHeader(source, &member, header, .{ .level = level });
        var fields: Fields = .{ .name_buffer = &name_buffer };
        var target: [512]u8 = undefined;
        const decoded = try decompressWithFields(member[0..member_len], &target, &fields);
        try testing.expectEqualStrings(source, target[0..decoded]);
        try testing.expectEqual(header.mtime, fields.header.mtime);
        try testing.expectEqualStrings("meta.txt", fields.header.name.?);
        try testing.expectEqual(@as(?Field, null), fields.cut);
    }
}

test "metadata: concatenated members decode under a per-member cap" {
    var first: [256]u8 = undefined;
    var second: [256]u8 = undefined;
    const first_len = try compressWithHeader("first member\n", &first, .{ .name = "one" }, .{});
    const second_len = try compressWithHeader("second member\n", &second, .{ .name = "two" }, .{});
    var joined: [512]u8 = undefined;
    fastmem.copy(u8, joined[0..first_len], first[0..first_len]);
    fastmem.copy(u8, joined[first_len .. first_len + second_len], second[0..second_len]);

    var name_a: [32]u8 = undefined;
    var name_b: [32]u8 = undefined;
    var fields = [_]Fields{ .{ .name_buffer = &name_a }, .{ .name_buffer = &name_b } };
    var target: [256]u8 = undefined;
    const decoded = try decodeAll(joined[0 .. first_len + second_len], &target, .{}, &fields);
    try testing.expectEqualStrings("first member\nsecond member\n", target[0..decoded]);
    try testing.expectEqualStrings("one", fields[0].header.name.?);
    try testing.expectEqualStrings("two", fields[1].header.name.?);

    // A member-cap binding failure and a target binding failure are distinct.
    var small: [8]u8 = undefined;
    try testing.expectError(error.MemberTooLarge, decodeAll(
        joined[0 .. first_len + second_len],
        &small,
        .{ .max_member_output = 4 },
        &fields,
    ));
    try testing.expectError(error.BufferTooSmall, decodeAll(
        joined[0 .. first_len + second_len],
        &small,
        .{},
        &fields,
    ));
}

test "metadata: retention limits cap each field and report the cut" {
    const header: Header = .{
        .extra = "0123456789abcdef",
        .name = "a-long-name.bin",
        .comment = "a long comment",
    };
    var member: [256]u8 = undefined;
    const member_len = try compressWithHeader("x", &member, header, .{});

    var extra_buffer: [32]u8 = undefined;
    var name_buffer: [32]u8 = undefined;
    var comment_buffer: [32]u8 = undefined;
    const cases = [_]struct {
        limits: Limits,
        field: Field,
        kept: []const u8,
    }{
        .{ .limits = .{ .max_extra = 3 }, .field = .extra, .kept = "012" },
        .{ .limits = .{ .max_name = 4 }, .field = .name, .kept = "a-lo" },
        .{ .limits = .{ .max_comment = 5 }, .field = .comment, .kept = "a lon" },
    };
    for (cases) |case| {
        var fields = [_]Fields{.{
            .extra_buffer = &extra_buffer,
            .name_buffer = &name_buffer,
            .comment_buffer = &comment_buffer,
        }};
        var target: [8]u8 = undefined;
        const decoded = try decodeAll(member[0..member_len], &target, case.limits, &fields);
        try testing.expectEqual(@as(usize, 1), decoded);
        try testing.expectEqual(case.field, fields[0].cut.?);
        const retained = switch (case.field) {
            .extra => fields[0].header.extra.?,
            .name => fields[0].header.name.?,
            .comment => fields[0].header.comment.?,
        };
        try testing.expectEqualStrings(case.kept, retained);
    }
}

test "metadata: failure leaves prior members and the failing header visible" {
    var first: [256]u8 = undefined;
    var second: [256]u8 = undefined;
    const first_len = try compressWithHeader("first\n", &first, .{ .name = "one" }, .{});
    const second_len = try compressWithHeader("second\n", &second, .{ .name = "two" }, .{});
    var joined: [512]u8 = undefined;
    fastmem.copy(u8, joined[0..first_len], first[0..first_len]);
    fastmem.copy(u8, joined[first_len .. first_len + second_len], second[0..second_len]);
    const both = joined[0 .. first_len + second_len];

    // Only one slot: the first member is decoded, the second is refused before
    // its header is parsed.
    var name_a: [32]u8 = undefined;
    var single = [_]Fields{.{ .name_buffer = &name_a }};
    var target: [64]u8 = undefined;
    try testing.expectError(error.TooManyMembers, decodeAll(both, &target, .{}, &single));
    try testing.expectEqualStrings("first\n", target[0..6]);
    try testing.expectEqualStrings("one", single[0].header.name.?);

    // Target binding: the failing member's header was parsed into fields[1].
    var name_b: [32]u8 = undefined;
    var two = [_]Fields{ .{ .name_buffer = &name_a }, .{ .name_buffer = &name_b } };
    try testing.expectError(error.BufferTooSmall, decodeAll(both, target[0..6], .{}, &two));
    try testing.expectEqualStrings("first\n", target[0..6]);
    try testing.expectEqualStrings("one", two[0].header.name.?);
    try testing.expectEqualStrings("two", two[1].header.name.?);
}

test "metadata: a target too small for the header is BufferTooSmall" {
    const source = "a body that will not fit in a one-byte target";
    const header: Header = .{ .name = "a-name-too-long-for-the-target" };
    var member: [256]u8 = undefined;
    const member_len = try compressWithHeader(source, &member, header, .{});
    var tiny: [4]u8 = undefined;
    try testing.expectError(error.BufferTooSmall, compressWithHeader(source, &tiny, header, .{}));
    var fields: Fields = .{};
    var target: [1]u8 = undefined;
    try testing.expectError(error.BufferTooSmall, decompressWithFields(member[0..member_len], &target, &fields));
}
