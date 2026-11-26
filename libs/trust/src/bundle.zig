//! Strict PEM root-bundle loading.
//!
//! Every certificate section must be well-formed, decode to one DER
//! certificate usable as an anchor, and carry no unknown PEM material.
//! Explanatory UTF-8 text is allowed only between sections.

const std = @import("std");
const tls = @import("tls");
const spki = @import("spki.zig");

pub const Certificate = struct {
    der: []const u8,
    key: spki.Digest,
};

pub const Error = error{
    OutOfMemory,
    EmptyBundle,
    InvalidText,
    MalformedMarker,
    MissingStart,
    MissingEnd,
    UnexpectedMarker,
    InvalidEncoding,
    InvalidCertificate,
    NotCertificateAuthority,
};

const begin_marker = "-----BEGIN CERTIFICATE-----";
const end_marker = "-----END CERTIFICATE-----";
const whitespace = " \t\r\n\x0c";
const decoder = std.base64.standard.decoderWithIgnore("\t\n\x0b\x0c\r ");

const Line = struct {
    text: []const u8,
    rest: []const u8,
};

fn nextLine(bytes: []const u8) Line {
    if (std.mem.indexOfScalar(u8, bytes, '\n')) |at|
        return .{ .text = bytes[0..at], .rest = bytes[at + 1 ..] };
    return .{ .text = bytes, .rest = &.{} };
}

fn explanatoryTextIsValid(text: []const u8) bool {
    if (!std.unicode.utf8ValidateSlice(text)) return false;
    if (std.mem.indexOf(u8, text, "-----") != null) return false;
    if ((std.mem.indexOf(u8, text, "BEGIN ") != null or
        std.mem.indexOf(u8, text, "END ") != null) and
        std.mem.indexOfScalar(u8, text, '-') != null) return false;
    if (std.mem.startsWith(u8, text, "BEGIN ") or std.mem.startsWith(u8, text, "END ")) return false;
    for (text) |byte| {
        if (byte < 0x20 and byte != '\t' and byte != '\n' and byte != '\r') return false;
        if (byte == 0x7f) return false;
    }
    return true;
}

fn anchorCertificate(alloc: std.mem.Allocator, body: []const u8) Error!Certificate {
    const scratch = try alloc.alloc(u8, decoder.calcSizeUpperBound(body.len));
    defer alloc.free(scratch);
    const decoded_len = decoder.decode(scratch, body) catch return error.InvalidEncoding;
    if (decoded_len == 0) return error.InvalidCertificate;
    const cert_der = try alloc.dupe(u8, scratch[0..decoded_len]);
    errdefer alloc.free(cert_der);
    if (!tls.der.validCertificate(cert_der)) return error.InvalidCertificate;
    const parsed = tls.Certificate.parse(.{ .buffer = cert_der, .index = 0 }) catch
        return error.InvalidCertificate;
    if (!parsed.is_ca) return error.NotCertificateAuthority;
    const key = spki.digest(cert_der) catch return error.InvalidCertificate;
    return .{ .der = cert_der, .key = key };
}

/// Decode every certificate in `pem`. All returned slices belong to `alloc`.
pub fn parse(alloc: std.mem.Allocator, pem: []const u8) Error![]Certificate {
    var certificates: std.ArrayList(Certificate) = .empty;
    errdefer certificates.deinit(alloc);

    var rest = pem;
    while (true) {
        rest = std.mem.trimStart(u8, rest, whitespace);
        if (rest.len == 0) break;
        const line = nextLine(rest);
        if (std.mem.eql(u8, std.mem.trim(u8, line.text, whitespace), begin_marker)) {
            var section_end: []const u8 = undefined;
            var body_len: usize = 0;
            var cursor = line.rest;
            while (true) {
                if (cursor.len == 0) return error.MissingEnd;
                const section_line = nextLine(cursor);
                const trimmed = std.mem.trim(u8, section_line.text, whitespace);
                if (std.mem.eql(u8, trimmed, end_marker)) {
                    section_end = section_line.rest;
                    break;
                }
                if (std.mem.startsWith(u8, trimmed, "-----")) return error.UnexpectedMarker;
                body_len += cursor.len - section_line.rest.len;
                cursor = section_line.rest;
            }
            const body_start = line.text.len + 1;
            const body = rest[body_start .. body_start + body_len];
            try certificates.append(alloc, try anchorCertificate(alloc, body));
            rest = section_end;
        } else {
            if (!explanatoryTextIsValid(line.text)) return error.MalformedMarker;
            rest = line.rest;
        }
    }
    if (certificates.items.len == 0) return error.EmptyBundle;
    return certificates.toOwnedSlice(alloc);
}

/// Release all allocations made by `parse`.
pub fn deinit(alloc: std.mem.Allocator, certificates: []Certificate) void {
    for (certificates) |certificate| alloc.free(certificate.der);
    alloc.free(certificates);
}

/// Strictly validate a bundle without retaining its certificates.
pub fn validate(alloc: std.mem.Allocator, pem: []const u8) Error!void {
    const certificates = try parse(alloc, pem);
    defer deinit(alloc, certificates);
}
