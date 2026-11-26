//! SubjectPublicKeyInfo framing and SHA-256 identity for DER certificates.
//!
//! RFC 5280 §4.1.2.7 defines SubjectPublicKeyInfo inside TBSCertificate. XSH
//! hashes the DER SEQUENCE that wraps those bytes, including a minimally
//! encoded length, so two certificates sharing a key share one identity.

const std = @import("std");

pub const Digest = [32]u8;

pub const Error = error{
    MalformedCertificate,
    MissingSubjectPublicKeyInfo,
};

const Element = struct {
    tag: u8,
    body: usize,
    end: usize,
};

fn element(bytes: []const u8, at: usize) ?Element {
    if (at + 2 > bytes.len) return null;
    const tag = bytes[at];
    const first = bytes[at + 1];
    var body = at + 2;
    var length: usize = 0;
    if (first < 0x80) {
        length = first;
    } else {
        const count: usize = first & 0x7f;
        if (count == 0 or count > 4 or body + count > bytes.len) return null;
        for (bytes[body..][0..count]) |byte| length = (length << 8) | byte;
        if (length < 0x80) return null;
        if (count > 1 and bytes[body] == 0) return null;
        body += count;
    }
    const end = std.math.add(usize, body, length) catch return null;
    if (end > bytes.len) return null;
    return .{ .tag = tag, .body = body, .end = end };
}

/// Encode a DER SEQUENCE header for `content_len` into `out`.
pub fn sequenceHeader(out: *[6]u8, content_len: usize) Error![]const u8 {
    if (content_len < 0x80) {
        out[0] = 0x30;
        out[1] = @intCast(content_len);
        return out[0..2];
    }
    if (content_len > std.math.maxInt(u32)) return error.MalformedCertificate;
    const length: u32 = @intCast(content_len);
    const bytes = [4]u8{
        @intCast(length >> 24),
        @intCast((length >> 16) & 0xff),
        @intCast((length >> 8) & 0xff),
        @intCast(length & 0xff),
    };
    var start: usize = 0;
    while (start < 3 and bytes[start] == 0) : (start += 1) {}
    const count = 4 - start;
    out[0] = 0x30;
    out[1] = 0x80 | @as(u8, @intCast(count));
    for (bytes[start..], 2..) |byte, i| out[i] = byte;
    return out[0 .. count + 2];
}

/// SHA-256 of the DER-encoded SubjectPublicKeyInfo of `der`.
pub fn digest(der: []const u8) Error!Digest {
    const outer = element(der, 0) orelse return error.MalformedCertificate;
    if (outer.tag != 0x30 or outer.end != der.len) return error.MalformedCertificate;
    const tbs = element(der, outer.body) orelse return error.MalformedCertificate;
    if (tbs.tag != 0x30 or tbs.end > outer.end) return error.MalformedCertificate;

    // Certificate ::= SEQUENCE { tbsCertificate, signatureAlgorithm,
    // signatureValue }. TBSCertificate carries an optional explicit version,
    // then serialNumber, signature, issuer, validity, subject and SPKI.
    const mandatory = [_]u8{ 0x02, 0x30, 0x30, 0x30, 0x30, 0x30 };
    var at = tbs.body;
    var field: usize = 0;
    while (at < tbs.end) {
        const child = element(der, at) orelse return error.MalformedCertificate;
        if (child.end > tbs.end) return error.MalformedCertificate;
        if (field == 0 and child.tag == 0xa0) {
            at = child.end;
            continue;
        }
        if (field >= mandatory.len or child.tag != mandatory[field])
            return error.MalformedCertificate;
        if (field == mandatory.len - 1) {
            var header: [6]u8 = undefined;
            const prefix = try sequenceHeader(&header, child.end - child.body);
            var hasher = std.crypto.hash.sha2.Sha256.init(.{});
            hasher.update(prefix);
            hasher.update(der[child.body..child.end]);
            return hasher.finalResult();
        }
        field += 1;
        at = child.end;
    }
    return error.MissingSubjectPublicKeyInfo;
}
