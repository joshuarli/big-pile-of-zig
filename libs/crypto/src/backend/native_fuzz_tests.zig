//! Fuzz targets for the native key loaders.
//!
//! A loader reads attacker-shaped bytes from a file. It must return a key or
//! an error, never panic. The corpus seeds the valid fixtures; the fuzzer
//! varies them and the surrounding bytes.

const std = @import("std");
const testing = std.testing;
const fixtures = @import("fixtures");
const native = @import("native.zig");

const max_len = 512;

fn fuzzLoaders(_: void, smith: *testing.Smith) anyerror!void {
    var bytes: [max_len]u8 = undefined;
    smith.bytes(&bytes);

    if (native.privateKeyFromDer(&bytes)) |key| {
        var copy = key;
        native.freeEcKey(&copy);
    } else |_| {}

    if (native.privateKeyFromPem(&bytes)) |key| {
        var copy = key;
        native.freeEcKey(&copy);
    } else |_| {}
}

test "fuzz: native DER and PEM loaders return or reject, never panic" {
    try testing.fuzz({}, fuzzLoaders, .{
        .corpus = &.{
            &fixtures.native_p256_pkcs8_der,
            &fixtures.native_p384_sec1_der,
            &fixtures.native_p256_sec1_der,
            fixtures.native_p256_sec1_pem,
            fixtures.native_ec_parameters_pem,
            fixtures.ed25519_key_pem,
        },
    });
}
