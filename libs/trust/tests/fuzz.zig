//! Certificates, bundles and policies against what built them, on Zig's
//! coverage-guided fuzzer. `zig build fuzz` runs each target once over its
//! seeds.

const std = @import("std");
const trust = @import("trust");
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

/// Appends one DER element around `parts`.
fn element(out: *std.ArrayList(u8), alloc: std.mem.Allocator, tag: u8, parts: []const []const u8) ![]const u8 {
    const start = out.items.len;
    var len: usize = 0;
    for (parts) |part| len += part.len;
    try out.append(alloc, tag);
    if (len < 0x80) {
        try out.append(alloc, @intCast(len));
    } else if (len < 0x100) {
        try out.appendSlice(alloc, &.{ 0x81, @intCast(len) });
    } else {
        try out.appendSlice(alloc, &.{ 0x82, @intCast(len >> 8), @truncate(len) });
    }
    for (parts) |part| try out.appendSlice(alloc, part);
    return out.items[start..];
}

const Certificate = struct {
    der: []const u8,
    key: []const u8,

    /// A version 3 certificate whose fields hold any bytes.
    fn write(alloc: std.mem.Allocator, smith: *Smith) !Certificate {
        const wrap = struct {
            fn wrap(a: std.mem.Allocator, tag: u8, parts: []const []const u8) ![]const u8 {
                var out: std.ArrayList(u8) = .empty;
                return element(&out, a, tag, parts);
            }
        }.wrap;
        var bytes: [5][]const u8 = undefined;
        for (&bytes) |*field| {
            // Lengths around those that change the form of the header.
            const text = try alloc.alloc(u8, switch (smith.valueRangeAtMost(u8, 0, 9)) {
                0 => 127,
                1 => 128,
                2 => 255,
                3 => 256,
                else => |n| n,
            });
            @memset(text, smith.value(u8));
            _ = smith.slice(text);
            field.* = text;
        }
        const algorithm = try wrap(alloc, 0x30, &.{bytes[0]});
        const key = try wrap(alloc, 0x30, &.{bytes[4]});
        const tbs = try wrap(alloc, 0x30, &.{
            "\xa0\x03\x02\x01\x02",
            try wrap(alloc, 0x02, &.{"\x01"}),
            algorithm,
            try wrap(alloc, 0x30, &.{bytes[1]}),
            try wrap(alloc, 0x30, &.{bytes[2]}),
            try wrap(alloc, 0x30, &.{bytes[3]}),
            key,
        });
        const signature = try wrap(alloc, 0x03, &.{"\x00sig"});
        return .{ .der = try wrap(alloc, 0x30, &.{ tbs, algorithm, signature }), .key = key };
    }
};

fn certificates(_: void, smith: *Smith) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const certificate: Certificate = try .write(arena, smith);
    try std.testing.expectEqual(.accepted, trust.anchor.check(certificate.der));
    var expected: trust.spki.Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(certificate.key, &expected, .{});
    try std.testing.expectEqual(expected, try trust.spki.digest(certificate.der));

    const cut = certificate.der[0..smith.index(certificate.der.len)];
    try std.testing.expectEqual(.bad_encoding, trust.anchor.check(cut));
    try std.testing.expectError(error.MalformedCertificate, trust.spki.digest(cut));

    // A changed byte can give any answer, but the two walks agree on what
    // holds a key.
    const changed = try arena.dupe(u8, certificate.der);
    changed[smith.index(changed.len)] = smith.value(u8);
    if (trust.anchor.check(changed) == .accepted) _ = try trust.spki.digest(changed);
}

const root_pem =
    \\-----BEGIN CERTIFICATE-----
    \\MIIBiTCCAS+gAwIBAgIUYzdXOaaSy4+qMqBhCb1RlSx+uskwCgYIKoZIzj0EAwIw
    \\ETEPMA0GA1UEAwwGcm9vdC1hMCAXDTI2MTAyMTE2NDQyMloYDzIxMjYwOTI3MTY0
    \\NDIyWjARMQ8wDQYDVQQDDAZyb290LWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC
    \\AARcP2UyLdgkd5fYxeNJTsg4NzPis/YuI9aOpSQdh39Xg0ABt9fuakMI/yaRMzjH
    \\9IOJ48a47y/CETqeHPm1jqaFo2MwYTAdBgNVHQ4EFgQUwZF2LXHG9HCa0fHnqlZG
    \\ZQvt77AwHwYDVR0jBBgwFoAUwZF2LXHG9HCa0fHnqlZGZQvt77AwDwYDVR0TAQH/
    \\BAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgdKlanzXx
    \\wTyOI1EX6qrW7L/SbQFbLo/bjxfrkMjLUS8CIQD4LQ8LDeEzq1LSK49qc8Uy/n0a
    \\xAPXzKgnnPJo3S06Qg==
    \\-----END CERTIFICATE-----
    \\
;

fn bundles(_: void, smith: *Smith) !void {
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    var sections: usize = 0;
    var plain = true;
    for (0..smith.valueRangeAtMost(u8, 0, 5)) |_| switch (smith.valueRangeAtMost(u8, 0, 7)) {
        0...2 => {
            try text.appendSlice(gpa, root_pem);
            sections += 1;
        },
        3 => try text.appendSlice(gpa, "# root a\n\n"),
        4 => {
            var line: [12]u8 = undefined;
            try text.appendSlice(gpa, line[0..smith.slice(&line)]);
            try text.append(gpa, '\n');
            plain = false;
        },
        5 => {
            try text.appendSlice(gpa, "-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n");
            plain = false;
        },
        6 => {
            try text.appendSlice(gpa, root_pem[0..smith.index(root_pem.len)]);
            plain = false;
        },
        else => if (text.items.len > 0) {
            text.items[smith.index(text.items.len)] = smith.value(u8);
            plain = false;
        },
    };
    const rejection = try trust.bundle.check(gpa, text.items);
    const parsed = trust.bundle.parse(gpa, text.items) catch |err| {
        if (plain) try std.testing.expectEqual(error.EmptyBundle, err);
        if (plain) try std.testing.expectEqual(0, sections);
        return;
    };
    defer trust.bundle.deinit(gpa, parsed);
    if (plain) try std.testing.expectEqual(sections, parsed.len);
    // XSH's checks refuse no text that reads, apart from the certificates
    // that its verifier would and control characters past ASCII.
    if (rejection) |refused| try std.testing.expect(refused == .certificate or refused == .text_control_character);
}

fn policies(_: void, smith: *Smith) !void {
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    const generation = smith.valueRangeAtMost(u64, 1, std.math.maxInt(u64));
    try text.writer.print("laputa-trust-policy-v1\ngeneration {d}\n", .{generation});
    const count = smith.valueRangeAtMost(u8, 0, 3);
    for (0..count) |index| {
        var digest = smith.value(trust.spki.Digest);
        digest[0] = @intCast(index);
        try text.writer.print("blocked-spki-sha256 {x}\n", .{&digest});
    }
    const parsed = try trust.policy.parse(gpa, text.written());
    defer gpa.free(parsed.blocked);
    try std.testing.expectEqual(generation, parsed.generation);
    try std.testing.expectEqual(count, parsed.blocked.len);

    // There is one text for a policy: a changed one is another policy, or none.
    const changed = try gpa.dupe(u8, text.written());
    defer gpa.free(changed);
    changed[smith.index(changed.len)] = smith.value(u8);
    const other = trust.policy.parse(gpa, changed) catch return;
    defer gpa.free(other.blocked);
    text.clearRetainingCapacity();
    try text.writer.print("laputa-trust-policy-v1\ngeneration {d}\n", .{other.generation});
    for (other.blocked) |*digest| try text.writer.print("blocked-spki-sha256 {x}\n", .{digest});
    try std.testing.expectEqualStrings(changed, text.written());
}

test "a certificate reads as it was written, and no prefix of it does" {
    try std.testing.fuzz({}, certificates, .{});
}

test "a bundle gives its certificates or an error" {
    try std.testing.fuzz({}, bundles, .{});
}

test "a policy has one text" {
    try std.testing.fuzz({}, policies, .{});
}
