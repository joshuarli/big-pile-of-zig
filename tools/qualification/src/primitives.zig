//! Qualification driver for the pure-Zig native crypto primitives.
//!
//! Modes:
//!   vectors <protocol> <results>   replay Wycheproof/CAVP expectations
//!   differential <protocol> <results> emit computed values for oracle comparison
//!   timing <iterations> <samples>  dudect-style fixed/random-secret t-test
//!   bench <operation> <iterations> throughput in nanoseconds per operation
const std = @import("std");
const crypto = std.crypto;
const mem = std.mem;

const qualification = @import("tls_qualification");
const native = qualification.native;
const Certificate = qualification.Certificate;
const CipherSuite = qualification.CipherSuite;
const SignatureScheme = qualification.SignatureScheme;

const Hkdf256 = crypto.kdf.hkdf.Hkdf(crypto.auth.hmac.sha2.HmacSha256);
const Hkdf512 = crypto.kdf.hkdf.Hkdf(crypto.auth.hmac.sha2.HmacSha512);
const Sha256 = crypto.hash.sha2.Sha256;
const Sha384 = crypto.hash.sha2.Sha384;
const Sha512 = crypto.hash.sha2.Sha512;
const MlKem768 = crypto.kem.ml_kem.MLKem768;

const reject = "reject";
const accept = "accept";

fn hexLower(alloc: std.mem.Allocator, bytes: []const u8) ![]u8 {
    if (bytes.len == 0) {
        const empty = try alloc.alloc(u8, 1);
        empty[0] = '-';
        return empty;
    }
    const alphabet = "0123456789abcdef";
    const out = try alloc.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |byte, i| {
        out[i * 2] = alphabet[byte >> 4];
        out[i * 2 + 1] = alphabet[byte & 0x0f];
    }
    return out;
}

fn decode(alloc: std.mem.Allocator, text: []const u8) ![]u8 {
    if (mem.eql(u8, text, "-") or text.len == 0) return alloc.alloc(u8, 0);
    const out = try alloc.alloc(u8, text.len / 2);
    _ = try std.fmt.hexToBytes(out, text);
    return out;
}

fn expectedOf(alloc: std.mem.Allocator, text: []const u8) ![]const u8 {
    _ = alloc;
    if (mem.startsWith(u8, text, "hex:")) return text[4..];
    if (mem.eql(u8, text, accept)) return accept;
    if (mem.eql(u8, text, reject)) return reject;
    return error.BadExpectation;
}

fn aeadDecrypt(
    alloc: std.mem.Allocator,
    suite: CipherSuite,
    key: []const u8,
    nonce: []const u8,
    aad: []const u8,
    ct: []const u8,
    tag: []const u8,
) ![]const u8 {
    if (nonce.len != native.aead_nonce_len or tag.len != native.aead_tag_len)
        return error.InvalidAeadInput;
    var ctx = try native.aeadInit(suite, key);
    defer native.aeadDeinit(&ctx);
    const plaintext = try alloc.alloc(u8, ct.len);
    native.aeadDecrypt(
        &ctx,
        plaintext,
        ct,
        tag[0..native.aead_tag_len],
        aad,
        nonce[0..native.aead_nonce_len],
    ) catch return error.AuthenticationFailed;
    return hexLower(alloc, plaintext);
}

fn fixed32(text: []const u8) ![32]u8 {
    if (text.len != 32) return error.WrongLength;
    return text[0..32].*;
}

fn verifyEcdsa(
    suite: SignatureScheme,
    public: []const u8,
    msg: []const u8,
    sig: []const u8,
) !void {
    var plain = switch (public.len) {
        65 => blk: {
            const point: [65]u8 = public[0..65].*;
            break :blk try native.p256PublicKeyFromRaw(&point);
        },
        97 => blk: {
            const point: [97]u8 = public[0..97].*;
            break :blk try native.p384PublicKeyFromRaw(&point);
        },
        else => return error.WrongLength,
    };
    defer native.freeEcKey(&plain);
    try native.signatureVerify(plain, suite, msg, sig);
}

fn verifyEd25519(public: []const u8, msg: []const u8, sig: []const u8) !void {
    const public_key = try fixed32(public);
    const pk = try crypto.sign.Ed25519.PublicKey.fromBytes(public_key);
    if (sig.len != crypto.sign.Ed25519.Signature.encoded_length)
        return error.WrongLength;
    const parsed = crypto.sign.Ed25519.Signature.fromBytes(sig[0..64].*);
    try parsed.verify(msg, pk);
}

fn verifyRsaPss(
    comptime H: type,
    public: []const u8,
    msg: []const u8,
    sig: []const u8,
) !void {
    try Certificate.rsa.PSSSignature.verifyDer(
        H,
        msg,
        sig,
        public,
        1024,
        Certificate.PssParameters.forTls(H),
    );
}

fn compute(alloc: std.mem.Allocator, fields: []const []const u8) ![]const u8 {
    const op = fields[0];
    if (mem.eql(u8, op, "x25519")) {
        if (fields.len < 3) return error.BadProtocol;
        const secret = try decode(alloc, fields[1]);
        const peer = try decode(alloc, fields[2]);
        if (secret.len != 32 or peer.len != 32) return error.WrongLength;
        const secret_key = try fixed32(secret);
        const peer_key = try fixed32(peer);
        var ours = try native.privateKeyFromSecret(&secret_key);
        defer native.x25519FreeKey(&ours);
        var theirs = try native.publicKeyFromRaw(&peer_key);
        defer native.x25519FreeKey(&theirs);
        var shared: [32]u8 = undefined;
        try native.sharedSecretDerive(&ours, &theirs, &shared);
        return hexLower(alloc, &shared);
    }
    if (mem.eql(u8, op, "p256") or mem.eql(u8, op, "p384")) {
        if (fields.len < 3) return error.BadProtocol;
        const is_p256 = mem.eql(u8, op, "p256");
        const secret = try decode(alloc, fields[1]);
        const peer = try decode(alloc, fields[2]);
        if (is_p256) {
            if (secret.len != 32 or peer.len != 65) return error.WrongLength;
            const scalar: [32]u8 = secret[0..32].*;
            const point: [65]u8 = peer[0..65].*;
            const ours = try native.p256PrivateKeyFromSecret(&scalar);
            const theirs = try native.p256PublicKeyFromRaw(&point);
            var shared: [32]u8 = undefined;
            try native.p256SharedSecretDerive(ours, theirs, &shared);
            return hexLower(alloc, &shared);
        }
        if (secret.len != 48 or peer.len != 97) return error.WrongLength;
        const scalar: [48]u8 = secret[0..48].*;
        const point: [97]u8 = peer[0..97].*;
        const ours = try native.p384PrivateKeyFromSecret(&scalar);
        const theirs = try native.p384PublicKeyFromRaw(&point);
        var shared: [48]u8 = undefined;
        try native.p384SharedSecretDerive(ours, theirs, &shared);
        return hexLower(alloc, &shared);
    }
    if (mem.eql(u8, op, "ecdsa_p256") or mem.eql(u8, op, "ecdsa_p384")) {
        if (fields.len < 4) return error.BadProtocol;
        const public = try decode(alloc, fields[1]);
        const msg = try decode(alloc, fields[2]);
        const sig = try decode(alloc, fields[3]);
        const scheme: SignatureScheme = if (mem.eql(u8, op, "ecdsa_p256"))
            .ecdsa_secp256r1_sha256
        else
            .ecdsa_secp384r1_sha384;
        try verifyEcdsa(scheme, public, msg, sig);
        return accept;
    }
    if (mem.eql(u8, op, "ed25519")) {
        if (fields.len < 4) return error.BadProtocol;
        const public = try decode(alloc, fields[1]);
        const msg = try decode(alloc, fields[2]);
        const sig = try decode(alloc, fields[3]);
        try verifyEd25519(public, msg, sig);
        return accept;
    }
    if (mem.startsWith(u8, op, "rsa_pkcs1_") or mem.startsWith(u8, op, "rsa_pss_")) {
        if (fields.len < 4) return error.BadProtocol;
        const public = try decode(alloc, fields[1]);
        const msg = try decode(alloc, fields[2]);
        const sig = try decode(alloc, fields[3]);
        if (mem.startsWith(u8, op, "rsa_pkcs1_")) {
            if (mem.endsWith(u8, op, "256")) {
                try Certificate.rsa.PKCS1v1_5Signature.verifyDer(Sha256, msg, sig, public);
            } else if (mem.endsWith(u8, op, "384")) {
                try Certificate.rsa.PKCS1v1_5Signature.verifyDer(Sha384, msg, sig, public);
            } else {
                try Certificate.rsa.PKCS1v1_5Signature.verifyDer(Sha512, msg, sig, public);
            }
        } else {
            if (mem.endsWith(u8, op, "256")) {
                try verifyRsaPss(Sha256, public, msg, sig);
            } else if (mem.endsWith(u8, op, "384")) {
                try verifyRsaPss(Sha384, public, msg, sig);
            } else {
                try verifyRsaPss(Sha512, public, msg, sig);
            }
        }
        return accept;
    }
    if (mem.eql(u8, op, "aes128_gcm") or mem.eql(u8, op, "aes256_gcm") or
        mem.eql(u8, op, "chacha20_poly1305"))
    {
        if (fields.len < 6) return error.BadProtocol;
        const key = try decode(alloc, fields[1]);
        const nonce = try decode(alloc, fields[2]);
        const aad = try decode(alloc, fields[3]);
        const ct = try decode(alloc, fields[4]);
        const tag = try decode(alloc, fields[5]);
        const suite: CipherSuite = if (mem.eql(u8, op, "aes128_gcm"))
            .aes_128_gcm_sha256
        else if (mem.eql(u8, op, "aes256_gcm"))
            .aes_256_gcm_sha384
        else
            .chacha20_poly1305_sha256;
        return aeadDecrypt(alloc, suite, key, nonce, aad, ct, tag);
    }
    if (mem.startsWith(u8, op, "hkdf")) {
        if (fields.len < 5) return error.BadProtocol;
        const ikm = try decode(alloc, fields[1]);
        const salt = try decode(alloc, fields[2]);
        const info = try decode(alloc, fields[3]);
        const len = try std.fmt.parseInt(usize, fields[4], 10);
        const out = try alloc.alloc(u8, len);
        if (mem.eql(u8, op, "hkdf256")) {
            const prk = Hkdf256.extract(salt, ikm);
            Hkdf256.expand(out, info, prk);
        } else {
            const prk = Hkdf512.extract(salt, ikm);
            Hkdf512.expand(out, info, prk);
        }
        return hexLower(alloc, out);
    }
    if (mem.startsWith(u8, op, "sha")) {
        if (fields.len < 2) return error.BadProtocol;
        const msg = try decode(alloc, fields[1]);
        var digest: [64]u8 = undefined;
        const len: usize = if (mem.eql(u8, op, "sha256")) blk: {
            Sha256.hash(msg, digest[0..32], .{});
            break :blk 32;
        } else if (mem.eql(u8, op, "sha384")) blk: {
            Sha384.hash(msg, digest[0..48], .{});
            break :blk 48;
        } else blk: {
            Sha512.hash(msg, &digest, .{});
            break :blk 64;
        };
        return hexLower(alloc, digest[0..len]);
    }
    if (mem.eql(u8, op, "mlkem_keygen")) {
        if (fields.len < 2) return error.BadProtocol;
        const seed = try decode(alloc, fields[1]);
        if (seed.len != MlKem768.seed_length) return error.WrongLength;
        var keypair = try MlKem768.KeyPair.generateDeterministic(seed[0..64].*);
        defer crypto.secureZero(u8, mem.asBytes(&keypair));
        const public = keypair.public_key.toBytes();
        const private = keypair.secret_key.toBytes();
        const a = try hexLower(alloc, &public);
        const b = try hexLower(alloc, &private);
        return std.fmt.allocPrint(alloc, "{s}{s}", .{ a, b });
    }
    return error.UnknownOperation;
}

const Counts = struct { pass: usize = 0, fail: usize = 0, skip: usize = 0 };

fn processFile(io: std.Io, alloc: std.mem.Allocator, mode: enum { vectors, differential }, in_path: []const u8, out_path: []const u8) !void {
    const dir = std.Io.Dir.cwd();
    const input = try dir.readFileAlloc(io, in_path, alloc, .limited(32 * 1024 * 1024));
    const out_file = try dir.createFile(io, out_path, .{ .truncate = true });
    defer out_file.close(io);
    var output_buffer: [64 * 1024]u8 = undefined;
    var out = out_file.writer(io, &output_buffer);
    const w = &out.interface;
    var counts: Counts = .{};
    var index: usize = 0;
    var lines = std.mem.splitScalar(u8, input, '\n');
    while (lines.next()) |raw| {
        const line = mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const a = arena.allocator();
        var tokens = std.mem.tokenizeScalar(u8, line, ' ');
        var fields: [8][]const u8 = undefined;
        var count: usize = 0;
        while (tokens.next()) |token| {
            if (count >= fields.len) return error.TooManyFields;
            fields[count] = token;
            count += 1;
        }
        if (count == 0) continue;
        index += 1;
        if (mem.eql(u8, fields[0], "skip")) {
            counts.skip += 1;
            try w.print("{d} skip {s}\n", .{ index, fields[1] });
            continue;
        }
        const result = compute(a, fields[0..count]) catch reject;
        if (mode == .differential) {
            try w.print("{d} {s}\n", .{ index, result });
            continue;
        }
        const expected = try expectedOf(a, fields[count - 1]);
        if (mem.eql(u8, result, expected)) {
            counts.pass += 1;
            try w.print("{d} pass\n", .{index});
        } else {
            counts.fail += 1;
            try w.print("{d} fail expected={s} got={s}\n", .{ index, expected, result });
        }
    }
    try w.flush();
    std.debug.print(
        "qualification: {s}: pass={d} fail={d} skip={d} total={d}\n",
        .{ if (mode == .vectors) "vectors" else "differential", counts.pass, counts.fail, counts.skip, index },
    );
    if (counts.fail != 0) return error.VectorMismatch;
}

fn sink(value: u64) void {
    const p: *volatile u64 = @ptrFromInt(@intFromPtr(&sink_storage));
    p.* +%= value;
}
var sink_storage: u64 = 0;

fn timing(io: std.Io, allocator: std.mem.Allocator, iterations: usize, samples: usize) !void {
    const secret_a: [32]u8 = @splat(0x42);
    var prng: std.Random.DefaultPrng = .init(0xb0f27);
    const random = prng.random();
    var key: [32]u8 = @splat(0);
    random.bytes(&key);
    var nonce: [12]u8 = @splat(0);
    random.bytes(&nonce);
    const plaintext: [8192]u8 = @splat(0x5a);
    const label = [_][]const u8{ "x25519", "chacha20-poly1305", "aes-256-gcm", "sha256" };

    for (label, 0..) |name, op| {
        var n = samples;
        if (n < 2) n = 2;
        const fixed = try allocator.alloc(u64, n);
        const varied = try allocator.alloc(u64, n);
        var warmup: usize = 0;
        while (warmup < 64) : (warmup += 1) _ = try oneTiming(io, op, secret_a, key, nonce, plaintext, random, false);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            // Bounded interleaving removes drift between the two populations.
            fixed[i] = try oneTiming(io, op, secret_a, key, nonce, plaintext, random, false);
            varied[i] = try oneTiming(io, op, secret_a, key, nonce, plaintext, random, true);
        }
        const stats = welch(fixed, varied);
        const verdict: []const u8 = if (@abs(stats.t) > 10.0) "LEAK-DETECTED" else "no-leak-detected";
        std.debug.print(
            "qualification: timing {s} iterations={d} samples={d} t={d:.3} fixed_ns={d:.1} random_ns={d:.1} {s}\n",
            .{ name, iterations, n, stats.t, stats.fixed_mean, stats.random_mean, verdict },
        );
        if (@abs(stats.t) > 10.0) return error.TimingLeakDetected;
    }
}

fn oneTiming(
    io: std.Io,
    op: usize,
    fixed_secret: [32]u8,
    key: [32]u8,
    nonce: [12]u8,
    plaintext: [8192]u8,
    random: std.Random,
    vary: bool,
) !u64 {
    var secret = fixed_secret;
    if (vary) random.bytes(&secret);
    const before = std.Io.Timestamp.now(io, .awake);
    switch (op) {
        0 => {
            var ours = try native.privateKeyFromSecret(&secret);
            defer native.x25519FreeKey(&ours);
            const public = try native.rawPublicKeyFromPrivate(&ours);
            var theirs = try native.publicKeyFromRaw(&public);
            defer native.x25519FreeKey(&theirs);
            var out: [32]u8 = undefined;
            try native.sharedSecretDerive(&ours, &theirs, &out);
            sink(out[0]);
        },
        1 => {
            var ctx = try native.aeadInit(.chacha20_poly1305_sha256, &key);
            defer native.aeadDeinit(&ctx);
            var ct: [plaintext.len]u8 = undefined;
            var tag: [16]u8 = undefined;
            try native.aeadEncrypt(&ctx, &ct, &tag, &plaintext, &.{}, &nonce);
            sink(tag[0]);
        },
        2 => {
            var ctx = try native.aeadInit(.aes_256_gcm_sha384, &key);
            defer native.aeadDeinit(&ctx);
            var ct: [plaintext.len]u8 = undefined;
            var tag: [16]u8 = undefined;
            try native.aeadEncrypt(&ctx, &ct, &tag, &plaintext, &.{}, &nonce);
            sink(tag[0]);
        },
        3 => {
            var digest: [32]u8 = undefined;
            Sha256.hash(&plaintext, &digest, .{});
            sink(digest[0]);
        },
        else => unreachable,
    }
    const after = std.Io.Timestamp.now(io, .awake);
    return @intCast(before.durationTo(after).toNanoseconds());
}

const Stats = struct { t: f64, fixed_mean: f64, random_mean: f64 };
fn welch(fixed: []const u64, varied: []const u64) Stats {
    var a: f64 = 0;
    var b: f64 = 0;
    for (fixed, varied) |x, y| {
        a += @floatFromInt(x);
        b += @floatFromInt(y);
    }
    const n: f64 = @floatFromInt(fixed.len);
    const am = a / n;
    const bm = b / n;
    var av: f64 = 0;
    var bv: f64 = 0;
    for (fixed, varied) |x, y| {
        const dx = @as(f64, @floatFromInt(x)) - am;
        const dy = @as(f64, @floatFromInt(y)) - bm;
        av += dx * dx;
        bv += dy * dy;
    }
    const se = @sqrt((av + bv) / (n - 1) / n);
    const t = if (se == 0) 0.0 else (am - bm) / se;
    return .{ .t = t, .fixed_mean = am, .random_mean = bm };
}

fn bench(io: std.Io, name: []const u8, iterations: usize) !void {
    var prng: std.Random.DefaultPrng = .init(0x9a17);
    const random = prng.random();
    var key: [32]u8 = undefined;
    random.bytes(&key);
    var nonce: [12]u8 = undefined;
    random.bytes(&nonce);
    const kem_seed: [64]u8 = @splat(0x11);
    const encaps_seed: [32]u8 = @splat(0x22);
    const before = std.Io.Timestamp.now(io, .awake);
    var i: usize = 0;
    while (i < iterations) : (i += 1) {
        if (mem.eql(u8, name, "sha256")) {
            var out: [32]u8 = undefined;
            Sha256.hash("qualification throughput payload", &out, .{});
            sink(out[0]);
        } else if (mem.eql(u8, name, "aes256_gcm_16b")) {
            var ctx = try native.aeadInit(.aes_256_gcm_sha384, &key);
            defer native.aeadDeinit(&ctx);
            var ct: [16]u8 = undefined;
            var tag: [16]u8 = undefined;
            try native.aeadEncrypt(&ctx, &ct, &tag, "0123456789abcdef", &.{}, &nonce);
            sink(tag[0]);
        } else if (mem.eql(u8, name, "chacha20_poly1305_16b")) {
            var ctx = try native.aeadInit(.chacha20_poly1305_sha256, &key);
            defer native.aeadDeinit(&ctx);
            var ct: [16]u8 = undefined;
            var tag: [16]u8 = undefined;
            try native.aeadEncrypt(&ctx, &ct, &tag, "0123456789abcdef", &.{}, &nonce);
            sink(tag[0]);
        } else if (mem.eql(u8, name, "x25519")) {
            const ours = try native.privateKeyFromSecret(&key);
            var ours_copy = ours;
            defer native.x25519FreeKey(&ours_copy);
            const public = try native.rawPublicKeyFromPrivate(&ours_copy);
            var theirs = try native.publicKeyFromRaw(&public);
            defer native.x25519FreeKey(&theirs);
            var out: [32]u8 = undefined;
            try native.sharedSecretDerive(&ours_copy, &theirs, &out);
            sink(out[0]);
        } else if (mem.eql(u8, name, "ed25519_sign")) {
            var keypair = try native.ed25519.keyPairFromSeed(&key);
            var sig: [64]u8 = undefined;
            _ = try native.ed25519.sign(&keypair, "qualification", &sig);
            sink(sig[0]);
        } else if (mem.eql(u8, name, "mlkem768_keygen")) {
            var keypair = try MlKem768.KeyPair.generateDeterministic(kem_seed);
            crypto.secureZero(u8, mem.asBytes(&keypair));
            sink(keypair.public_key.toBytes()[0]);
        } else if (mem.eql(u8, name, "mlkem768_encaps")) {
            var kp = try MlKem768.KeyPair.generateDeterministic(kem_seed);
            const encapsulated = kp.public_key.encapsDeterministic(&encaps_seed);
            sink(encapsulated.shared_secret[0]);
        } else {
            return error.UnknownBenchmark;
        }
    }
    const after = std.Io.Timestamp.now(io, .awake);
    const ns: u64 = @intCast(before.durationTo(after).toNanoseconds());
    std.debug.print(
        "qualification: bench native {s} iterations={d} total_ns={d} ns_per_op={d:.1}\n",
        .{ name, iterations, ns, @as(f64, @floatFromInt(ns)) / @as(f64, @floatFromInt(iterations)) },
    );
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var args = std.process.Args.Iterator.init(init.minimal.args);
    defer args.deinit();
    _ = args.next();
    const mode = args.next() orelse return error.Usage;
    if (mem.eql(u8, mode, "vectors")) {
        const in_path = args.next() orelse return error.Usage;
        const out_path = args.next() orelse return error.Usage;
        try processFile(init.io, arena, .vectors, in_path, out_path);
    } else if (mem.eql(u8, mode, "differential")) {
        const in_path = args.next() orelse return error.Usage;
        const out_path = args.next() orelse return error.Usage;
        try processFile(init.io, arena, .differential, in_path, out_path);
    } else if (mem.eql(u8, mode, "timing")) {
        const iterations = try std.fmt.parseInt(usize, args.next() orelse return error.Usage, 10);
        const samples = try std.fmt.parseInt(usize, args.next() orelse return error.Usage, 10);
        try timing(init.io, arena, iterations, samples);
    } else if (mem.eql(u8, mode, "bench")) {
        const name = args.next() orelse return error.Usage;
        const iterations = try std.fmt.parseInt(usize, args.next() orelse return error.Usage, 10);
        try bench(init.io, name, iterations);
    } else {
        return error.Usage;
    }
}
