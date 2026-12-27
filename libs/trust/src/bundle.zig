//! Strict PEM root-bundle loading.
//!
//! Every certificate section must be well-formed, decode to one DER
//! certificate usable as an anchor, and carry no unknown PEM material.
//! Explanatory UTF-8 text is allowed only between sections.

const std = @import("std");
const tls = @import("tls");
const spki = @import("spki.zig");
const anchor = @import("anchor.zig");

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
    errdefer {
        for (certificates.items) |certificate| alloc.free(certificate.der);
        certificates.deinit(alloc);
    }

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
            try certificates.ensureUnusedCapacity(alloc, 1);
            certificates.appendAssumeCapacity(try anchorCertificate(alloc, body));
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

/// A base64 failure in a PEM section, named as rustls-pki-types names it.
pub const Base64Failure = union(enum) {
    invalid_character: u8,
    premature_padding,
    invalid_trailing_padding,
};

/// Why XSH's `net.validate_root_bundle` refuses a bundle. Slices borrow the
/// bundle passed to `check`.
pub const Rejection = union(enum) {
    no_certificates,
    text_not_utf8,
    marker_outside_section,
    text_control_character,
    marker_inside_section,
    missing_end_marker,
    /// rustls-pemfile reached the end of a section without its END line; holds the label.
    pem_missing_section_end: []const u8,
    /// rustls-pemfile could not parse a BEGIN line; holds the line.
    pem_illegal_section_start: []const u8,
    pem_base64: Base64Failure,
    missing_section,
    data_after_section,
    not_certificate,
    certificate: anchor.Verdict,

    /// Write the message XSH reports for this rejection.
    pub fn format(rejection: Rejection, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (rejection) {
            .no_certificates => try writer.writeAll("root bundle contains no certificates"),
            .text_not_utf8 => try writer.writeAll("root bundle explanatory text must be UTF-8"),
            .marker_outside_section => try writer.writeAll("unexpected or malformed PEM marker outside certificate section"),
            .text_control_character => try writer.writeAll("root bundle explanatory text contains control characters"),
            .marker_inside_section => try writer.writeAll("unexpected PEM marker inside certificate section"),
            .missing_end_marker => try writer.writeAll("missing certificate PEM end marker"),
            .pem_missing_section_end => |label| {
                try writer.writeAll("invalid certificate PEM: MissingSectionEnd { end_marker: ");
                try writeByteList(writer, label);
                try writer.writeAll(" }");
            },
            .pem_illegal_section_start => |line| {
                try writer.writeAll("invalid certificate PEM: IllegalSectionStart { line: ");
                try writeByteList(writer, line);
                try writer.writeAll(" }");
            },
            .pem_base64 => |failure| switch (failure) {
                .invalid_character => |byte| try writer.print("invalid certificate PEM: Base64Decode(\"InvalidCharacter({d})\")", .{byte}),
                .premature_padding => try writer.writeAll("invalid certificate PEM: Base64Decode(\"PrematurePadding\")"),
                .invalid_trailing_padding => try writer.writeAll("invalid certificate PEM: Base64Decode(\"InvalidTrailingPadding\")"),
            },
            .missing_section => try writer.writeAll("missing certificate PEM section"),
            .data_after_section => try writer.writeAll("unexpected data after certificate PEM section"),
            .not_certificate => try writer.writeAll("root bundle contains a non-certificate PEM section"),
            .certificate => |verdict| try writer.writeAll(switch (verdict) {
                .accepted => unreachable,
                .bad_encoding => "invalid certificate DER: invalid peer certificate: BadEncoding",
                .signature_algorithm_mismatch => "invalid certificate DER: invalid peer certificate: Other(OtherError(SignatureAlgorithmMismatch))",
                .extension_value_invalid => "invalid certificate DER: invalid peer certificate: Other(OtherError(ExtensionValueInvalid))",
            }),
        }
    }
};

fn writeByteList(writer: *std.Io.Writer, bytes: []const u8) std.Io.Writer.Error!void {
    try writer.writeByte('[');
    for (bytes, 0..) |byte, index| {
        if (index != 0) try writer.writeAll(", ");
        try writer.print("{d}", .{byte});
    }
    try writer.writeByte(']');
}

/// Validate `pem` as XSH's `net.validate_root_bundle` does and return the
/// first rejection, or null when every certificate section is accepted.
/// Unlike `parse`, a root need not be a CA certificate: XSH checks bundle
/// structure and anchor encoding only. `gpa` holds scratch released before
/// returning.
pub fn check(gpa: std.mem.Allocator, pem: []const u8) error{OutOfMemory}!?Rejection {
    var certificates: usize = 0;
    var rest = pem;
    while (true) {
        rest = std.mem.trimStart(u8, rest, whitespace);
        if (rest.len == 0) break;
        const first = inclusiveLine(rest);
        const heading = std.mem.trim(u8, first, whitespace);
        if (!std.mem.eql(u8, heading, begin_marker)) {
            if (explanatoryText(heading)) |rejection| return rejection;
            rest = rest[first.len..];
            continue;
        }
        var length = first.len;
        const ended = while (length < rest.len) {
            const line = inclusiveLine(rest[length..]);
            length += line.len;
            const trimmed = std.mem.trim(u8, line, whitespace);
            if (std.mem.eql(u8, trimmed, end_marker)) break true;
            if (std.mem.startsWith(u8, trimmed, "-----")) return .marker_inside_section;
        } else false;
        if (!ended) return .missing_end_marker;
        if (try certificateSection(gpa, rest[0..length])) |rejection| return rejection;
        certificates += 1;
        rest = rest[length..];
    }
    if (certificates == 0) return .no_certificates;
    return null;
}

fn inclusiveLine(bytes: []const u8) []const u8 {
    const end = if (std.mem.indexOfScalar(u8, bytes, '\n')) |at| at + 1 else bytes.len;
    return bytes[0..end];
}

fn explanatoryText(text: []const u8) ?Rejection {
    const view = std.unicode.Utf8View.init(text) catch return .text_not_utf8;
    const has_marker_word = std.mem.indexOf(u8, text, "BEGIN ") != null or std.mem.indexOf(u8, text, "END ") != null;
    if (std.mem.indexOf(u8, text, "-----") != null or
        (has_marker_word and std.mem.indexOfScalar(u8, text, '-') != null) or
        std.mem.startsWith(u8, text, "BEGIN ") or std.mem.startsWith(u8, text, "END ")) return .marker_outside_section;
    var points = view.iterator();
    while (points.nextCodepoint()) |point| {
        const control = point < 0x20 or (point >= 0x7f and point <= 0x9f);
        if (control and point != '\t' and point != '\r' and point != '\n') return .text_control_character;
    }
    return null;
}

const SectionKind = enum { certificate, public_key, rsa_private_key, private_key, ec_private_key, crl, csr, ech_config_list };

const section_labels = std.StaticStringMap(SectionKind).initComptime(.{
    .{ "CERTIFICATE", .certificate },
    .{ "PUBLIC KEY", .public_key },
    .{ "RSA PRIVATE KEY", .rsa_private_key },
    .{ "PRIVATE KEY", .private_key },
    .{ "EC PRIVATE KEY", .ec_private_key },
    .{ "X509 CRL", .crl },
    .{ "CERTIFICATE REQUEST", .csr },
    .{ "ECHCONFIG", .ech_config_list },
});

fn nextPemLine(current: *[]const u8) ?[]const u8 {
    if (current.len == 0) return null;
    const end = std.mem.indexOfAny(u8, current.*, "\n\r") orelse {
        const line = current.*;
        current.* = &.{};
        return line;
    };
    const line = current.*[0..end];
    current.* = current.*[end + 1 ..];
    return line;
}

fn isSectionEnd(line: []const u8, label: []const u8) bool {
    if (!std.mem.startsWith(u8, line, "-----END ")) return false;
    const rest = line["-----END ".len..];
    if (!std.mem.startsWith(u8, rest, label)) return false;
    return std.mem.startsWith(u8, rest[label.len..], "-----");
}

/// Read one certificate section as rustls-pemfile `read_one_from_slice`
/// does and add it to an empty root store.
fn certificateSection(gpa: std.mem.Allocator, section: []const u8) error{OutOfMemory}!?Rejection {
    var encoded: std.ArrayList(u8) = .empty;
    defer encoded.deinit(gpa);

    var current = section;
    while (true) {
        encoded.clearRetainingCapacity();
        var label: ?[]const u8 = null;
        const kind = while (true) {
            const line = nextPemLine(&current) orelse {
                if (label) |open| return .{ .pem_missing_section_end = open };
                return .missing_section;
            };
            if (std.mem.startsWith(u8, line, "-----BEGIN ")) {
                var trailer: usize = 0;
                var label_end = line.len;
                var index = line.len;
                while (index > 0) {
                    index -= 1;
                    switch (line[index]) {
                        '-' => {
                            trailer += 1;
                            label_end = index;
                        },
                        '\n', '\r', ' ' => {},
                        else => break,
                    }
                }
                if (trailer != 5) return .{ .pem_illegal_section_start = line };
                label = line["-----BEGIN ".len..label_end];
                continue;
            }
            if (label) |open| if (isSectionEnd(line, open)) {
                if (section_labels.get(open)) |known| break known;
                label = null;
                encoded.clearRetainingCapacity();
                continue;
            };
            if (label != null) try encoded.appendSlice(gpa, line);
        };
        const der = try gpa.alloc(u8, (encoded.items.len + 3) / 4 * 3);
        defer gpa.free(der);
        const decoded = switch (decodeBase64(encoded.items, der)) {
            .bytes => |bytes| bytes,
            .failed => |failure| return .{ .pem_base64 = failure },
        };
        if (kind == .ech_config_list) continue;
        if (std.mem.trim(u8, current, whitespace).len != 0) return .data_after_section;
        if (kind != .certificate) return .not_certificate;
        const verdict = anchor.check(decoded);
        if (verdict != .accepted) return .{ .certificate = verdict };
        return null;
    }
}

const Decoded = union(enum) { bytes: []const u8, failed: Base64Failure };

/// rustls-pki-types' public base64 decoder: ASCII whitespace from tab to
/// carriage return and space is skipped, padding must end the input.
fn decodeBase64(input: []const u8, output: []u8) Decoded {
    var buffer: u64 = 0;
    var used: u6 = 0;
    var pad_mask: u8 = 0;
    var written: usize = 0;
    for (input) |byte| {
        const item: u64, const pad: u8 = switch (byte) {
            'A'...'Z' => .{ byte - 'A', 0 },
            'a'...'z' => .{ byte - 'a' + 26, 0 },
            '0'...'9' => .{ byte - '0' + 52, 0 },
            '+' => .{ 62, 0 },
            '/' => .{ 63, 0 },
            '=' => .{ 0, 1 },
            '\t'...'\r', ' ' => continue,
            else => return .{ .failed = .{ .invalid_character = byte } },
        };
        if (used == 8) {
            if (pad_mask != 0) return .{ .failed = .premature_padding };
            for (0..6) |index| output[written + index] = @truncate(buffer >> @intCast(40 - 8 * index));
            written += 6;
            buffer = 0;
            used = 0;
            pad_mask = 0;
        }
        buffer |= item << @intCast(42 - 6 * @as(u32, used));
        pad_mask |= pad << @intCast(used);
        used += 1;
    }
    if (used > 4) {
        if (pad_mask & 0b1111 != 0) return .{ .failed = .premature_padding };
        for (0..3) |index| output[written + index] = @truncate(buffer >> @intCast(40 - 8 * index));
        buffer <<= 24;
        pad_mask >>= 4;
        used -= 4;
        written += 3;
    }
    const tail: usize = switch (used) {
        0 => if (pad_mask == 0) 0 else return .{ .failed = .invalid_trailing_padding },
        4 => switch (pad_mask) {
            0b0000 => 3,
            0b1000 => 2,
            0b1100 => 1,
            else => return .{ .failed = .invalid_trailing_padding },
        },
        3 => if (pad_mask == 0) 2 else return .{ .failed = .invalid_trailing_padding },
        2 => if (pad_mask == 0) 1 else return .{ .failed = .invalid_trailing_padding },
        else => return .{ .failed = .invalid_trailing_padding },
    };
    for (0..tail) |index| output[written + index] = @truncate(buffer >> @intCast(40 - 8 * index));
    return .{ .bytes = output[0 .. written + tail] };
}
