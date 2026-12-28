//! Trust-anchor acceptance as XSH's root store applies it.
//!
//! XSH adds each root with rustls' `RootCertStore::add`, which runs
//! webpki 0.103 `anchor_from_trusted_cert`: a v3 certificate's envelope,
//! TBS fields and remembered extensions are parsed, unknown critical
//! extensions are ignored, and a certificate without a v3 version falls back
//! to a v1 parse. Signatures, validity dates and the CA bit are not checked.

const std = @import("std");

/// The outcome of adding one DER certificate as a trust anchor.
pub const Verdict = enum {
    accepted,
    /// webpki `BadDer` or `TrailingData`, which rustls reports as `BadEncoding`.
    bad_encoding,
    signature_algorithm_mismatch,
    extension_value_invalid,
};

const Fault = error{ BadDer, UnsupportedCertVersion, SignatureAlgorithmMismatch, ExtensionValueInvalid };

const tag_boolean = 0x01;
const tag_integer = 0x02;
const tag_bit_string = 0x03;
const tag_octet_string = 0x04;
const tag_oid = 0x06;
const tag_sequence = 0x30;
const tag_version = 0xa0;
const tag_extensions = 0xa3;
const size_limit = 0xffff;

const Reader = struct {
    bytes: []const u8,
    at: usize = 0,

    fn atEnd(reader: Reader) bool {
        return reader.at == reader.bytes.len;
    }

    fn byte(reader: *Reader) Fault!u8 {
        if (reader.atEnd()) return error.BadDer;
        reader.at += 1;
        return reader.bytes[reader.at - 1];
    }

    fn take(reader: *Reader, length: usize) Fault![]const u8 {
        if (reader.bytes.len - reader.at < length) return error.BadDer;
        reader.at += length;
        return reader.bytes[reader.at - length .. reader.at];
    }

    fn peek(reader: Reader, tag: u8) bool {
        return !reader.atEnd() and reader.bytes[reader.at] == tag;
    }

    fn expect(reader: *Reader, tag: u8) Fault![]const u8 {
        const found = try reader.byte();
        if (found & 0x1f == 0x1f) return error.BadDer;
        const first = try reader.byte();
        const length: usize = switch (first) {
            0...0x7f => first,
            0x81...0x84 => blk: {
                const count = first - 0x80;
                var value: usize = 0;
                for (0..count) |_| value = (value << 8) | try reader.byte();
                const minimum = if (count == 1) 0x80 else @as(usize, 1) << @intCast(8 * (count - 1));
                if (value < minimum) return error.BadDer;
                break :blk value;
            },
            else => return error.BadDer,
        };
        if (length >= size_limit) return error.BadDer;
        const value = try reader.take(length);
        if (found != tag) return error.BadDer;
        return value;
    }

    fn finish(reader: Reader) Fault!void {
        if (!reader.atEnd()) return error.BadDer;
    }
};

/// Classify `der` as rustls' `RootCertStore::add` would.
pub fn check(der: []const u8) Verdict {
    parseV3(der) catch |err| return switch (err) {
        error.UnsupportedCertVersion => if (parseV1(der)) .accepted else |_| .bad_encoding,
        error.BadDer => .bad_encoding,
        error.SignatureAlgorithmMismatch => .signature_algorithm_mismatch,
        error.ExtensionValueInvalid => .extension_value_invalid,
    };
    return .accepted;
}

fn parseV3(der: []const u8) Fault!void {
    var outer: Reader = .{ .bytes = der };
    var signed: Reader = .{ .bytes = try outer.expect(tag_sequence) };
    const tbs = try signed.expect(tag_sequence);
    const algorithm = try signed.expect(tag_sequence);
    try bitStringWithNoUnusedBits(&signed);
    try signed.finish();
    try outer.finish();

    var fields: Reader = .{ .bytes = tbs };
    try version3(&fields);
    _ = try fields.expect(tag_integer);
    const signature = try fields.expect(tag_sequence);
    if (!std.mem.eql(u8, signature, algorithm)) return error.SignatureAlgorithmMismatch;
    for (0..4) |_| _ = try fields.expect(tag_sequence);
    if (!fields.atEnd()) {
        var tagged: Reader = .{ .bytes = try fields.expect(tag_extensions) };
        var list: Reader = .{ .bytes = try tagged.expect(tag_sequence) };
        var remembered: std.bit_set.Static(256) = .empty;
        while (!list.atEnd()) {
            var extension: Reader = .{ .bytes = try list.expect(tag_sequence) };
            try rememberExtension(&extension, &remembered);
            try extension.finish();
        }
        try tagged.finish();
    }
    try fields.finish();
}

fn version3(fields: *Reader) Fault!void {
    const body = fields.expect(tag_version) catch return error.UnsupportedCertVersion;
    var version: Reader = .{ .bytes = body };
    if (try smallNonnegativeInteger(&version) != 2) return error.UnsupportedCertVersion;
    if (!version.atEnd()) return error.UnsupportedCertVersion;
}

fn smallNonnegativeInteger(reader: *Reader) Fault!u8 {
    const value = try reader.expect(tag_integer);
    if (value.len == 0) return error.BadDer;
    const digits = if (value[0] == 0 and value.len > 1) blk: {
        if (value[1] & 0x80 == 0) return error.BadDer;
        break :blk value[1..];
    } else if (value[0] & 0x80 != 0) return error.BadDer else value;
    if (digits.len != 1) return error.BadDer;
    return digits[0];
}

fn bitStringWithNoUnusedBits(reader: *Reader) Fault!void {
    var bits: Reader = .{ .bytes = try reader.expect(tag_bit_string) };
    if (try bits.byte() != 0) return error.BadDer;
}

fn rememberExtension(extension: *Reader, remembered: *std.bit_set.Static(256)) Fault!void {
    const id = try extension.expect(tag_oid);
    if (extension.peek(tag_boolean)) {
        var critical: Reader = .{ .bytes = try extension.expect(tag_boolean) };
        const flag = try critical.byte();
        if (flag != 0x00 and flag != 0xff) return error.BadDer;
        try critical.finish();
    }
    const value = try extension.expect(tag_octet_string);
    if (id.len != 3 or id[0] != 0x55 or id[1] != 0x1d) return;
    const kind = id[2];
    switch (kind) {
        15, 17, 19, 30, 31, 37 => {},
        else => return,
    }
    if (remembered.isSet(kind)) return error.ExtensionValueInvalid;
    if (kind != 15) {
        var contents: Reader = .{ .bytes = value };
        _ = try contents.expect(tag_sequence);
        try contents.finish();
    }
    remembered.set(kind);
}

fn parseV1(der: []const u8) Fault!void {
    var outer: Reader = .{ .bytes = der };
    var certificate: Reader = .{ .bytes = try outer.expect(tag_sequence) };
    var fields: Reader = .{ .bytes = try certificate.expect(tag_sequence) };
    _ = try fields.expect(tag_integer);
    for (0..5) |_| _ = try fields.expect(tag_sequence);
    try fields.finish();
    _ = try certificate.expect(tag_sequence);
    _ = try certificate.expect(tag_bit_string);
    try certificate.finish();
    try outer.finish();
}
