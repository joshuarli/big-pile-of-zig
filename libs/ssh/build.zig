const std = @import("std");

fn developmentMode(b: *std.Build) !bool {
    if (comptime @hasDecl(std.Build, "root")) b.dependOnFileMetadata(b.path(".development"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    build_root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

const AlgorithmOptions = struct {
    kex_mlkem1024nistp384_sha384: bool = true,
    kex_mlkem768nistp256_sha256: bool = true,
    kex_mlkem768x25519_sha256: bool = true,
    kex_curve25519_sha256: bool = true,
    kex_ecdh_sha2_nistp384: bool = true,
    kex_ecdh_sha2_nistp256: bool = true,
    cipher_aes256_gcm: bool = true,
    cipher_chacha20_poly1305: bool = true,
    cipher_aes128_gcm: bool = true,
    cipher_aes256_ctr: bool = true,
    cipher_aes192_ctr: bool = true,
    cipher_aes128_ctr: bool = true,
    mac_hmac_sha2_512_etm: bool = true,
    mac_hmac_sha2_256_etm: bool = true,
    mac_hmac_sha2_512: bool = true,
    mac_hmac_sha2_256: bool = true,
    sig_ssh_mldsa87_p384: bool = true,
    sig_ssh_mldsa44_ed25519: bool = true,
    sig_ecdsa_sha2_nistp384: bool = true,
    sig_ssh_ed25519: bool = true,
    sig_ecdsa_sha2_nistp256: bool = true,
    sig_rsa_sha2_512: bool = true,
    sig_rsa_sha2_256: bool = true,
};

fn addOptions(options: *std.Build.Step.Options, algorithms: AlgorithmOptions) void {
    options.addOption(bool, "unsafe_secret_tracing", false);
    options.addOption([]const u8, "trace_level", "off");
    options.addOption(u8, "channel_capacity", 4);
    options.addOption([]const u8, "version", "0.1.0");
    inline for (@typeInfo(AlgorithmOptions).@"struct".field_names) |name| {
        options.addOption(bool, name, @field(algorithms, name));
    }
}

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const options = b.addOptions();
    addOptions(options, .{
        .kex_mlkem1024nistp384_sha384 = false,
        .kex_mlkem768nistp256_sha256 = false,
        .kex_mlkem768x25519_sha256 = true,
        .kex_curve25519_sha256 = true,
        .kex_ecdh_sha2_nistp384 = false,
        .kex_ecdh_sha2_nistp256 = false,
        .cipher_aes256_gcm = true,
        .cipher_chacha20_poly1305 = true,
        .cipher_aes128_gcm = true,
        .cipher_aes256_ctr = false,
        .cipher_aes192_ctr = false,
        .cipher_aes128_ctr = false,
        .mac_hmac_sha2_512_etm = false,
        .mac_hmac_sha2_256_etm = false,
        .mac_hmac_sha2_512 = false,
        .mac_hmac_sha2_256 = false,
        .sig_ssh_mldsa87_p384 = false,
        .sig_ssh_mldsa44_ed25519 = false,
        .sig_ecdsa_sha2_nistp384 = false,
        .sig_ssh_ed25519 = true,
        .sig_ecdsa_sha2_nistp256 = false,
        .sig_rsa_sha2_512 = false,
        .sig_rsa_sha2_256 = false,
    });

    const mod = b.addModule("ssh", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    mod.addOptions("sshz_build_options", options);

    if (!(try developmentMode(b))) return;

    const testingx_dep = b.lazyDependency("testingx", .{ .target = target });
    const test_runner: ?std.Build.Step.Compile.TestRunner = if (testingx_dep) |dep|
        .{ .path = dep.path("src/runner.zig"), .mode = .simple }
    else
        null;

    const test_step = b.step("test", "Run the ssh transport and policy tests");
    const peer_mod = b.createModule(.{
        .root_source_file = b.path("test/openssh_peer.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "ssh", .module = mod },
            .{ .name = "sshz", .module = mod },
        },
    });
    peer_mod.addOptions("sshz_build_options", options);
    const peer_tests = b.addTest(.{ .root_module = peer_mod, .test_runner = test_runner });
    const peer_step = b.step("test-openssh-peer", "Run a handshake against a local OpenSSH peer");
    peer_step.dependOn(&b.addRunArtifact(peer_tests).step);

    const rekey_consumer_mod = b.createModule(.{
        .root_source_file = b.path("test/rekey_interop.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "ssh", .module = mod },
        },
    });
    rekey_consumer_mod.addOptions("sshz_build_options", options);
    const rekey_consumer = b.addExecutable(.{
        .name = "rekey-interop-consumer",
        .root_module = rekey_consumer_mod,
    });
    b.installArtifact(rekey_consumer);
    const rekey_step = b.step("test-rekey-peers", "Drive rekey against pinned OpenSSH and Dropbear peers");
    const rekey_lane = b.addSystemCommand(&.{ "sh", "libs/ssh/test/rekey-peers.sh" });
    rekey_lane.has_side_effects = true;
    rekey_step.dependOn(&rekey_lane.step);

    const parser_safety_step = b.step("test-key-parser-safety", "Run key parser tests in Debug and ReleaseSafe");
    for ([_]std.builtin.OptimizeMode{ .Debug, .ReleaseSafe }) |safety_mode| {
        const parser_mod = b.createModule(.{
            .root_source_file = b.path("src/privkey.zig"),
            .target = target,
            .optimize = safety_mode,
            .imports = &.{
                .{ .name = "ssh", .module = mod },
                .{ .name = "sshz", .module = mod },
            },
        });
        parser_mod.addOptions("sshz_build_options", options);
        const parser_tests = b.addTest(.{ .root_module = parser_mod, .test_runner = test_runner });
        parser_safety_step.dependOn(&b.addRunArtifact(parser_tests).step);
    }

    for ([_][]const u8{
        "src/test.zig",
        "src/exec.zig",
        "src/receive_completion_test.zig",
        "src/trace_gate_test.zig",
        "src/trace_off_test.zig",
        "src/policy_test.zig",
        "src/xsh_trust.zig",
        "test/malformed.zig",
        "src/agent.zig",
        "src/key_file.zig",
        "src/agent_client.zig",
        "src/userauth.zig",
        "test/agent_auth_test.zig",
        "test/xsh_contract.zig",
    }) |root| {
        const test_mod = b.createModule(.{
            .root_source_file = b.path(root),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "ssh", .module = mod },
                .{ .name = "sshz", .module = mod },
            },
        });
        test_mod.addOptions("sshz_build_options", options);
        const tests = b.addTest(.{ .root_module = test_mod, .test_runner = test_runner });
        const run = b.addRunArtifact(tests);
        if (std.mem.eql(u8, root, "test/xsh_contract.zig")) {
            run.setCwd(b.path("../.."));
        }
        run.has_side_effects = true;
        test_step.dependOn(&run.step);
    }

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "ssh", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
