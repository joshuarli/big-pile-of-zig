//! Local OpenSSH peer lane for the ssh transport.
//!
//! The shipped client never shells out to OpenSSH. This test does: it starts
//! a loopback sshd with the XSH algorithm subset, then drives the transport
//! over a real TCP socket with no transport code in the library.
const std = @import("std");
const Io = std.Io;
const testing = std.testing;
const ssh = @import("ssh");

const dir = ".work/tmp/ssh-openssh-peer";
const host = "127.0.0.1";

fn localUser(io: Io, allocator: std.mem.Allocator) ![]u8 {
    var child = try std.process.spawn(io, .{
        .argv = &.{ "/usr/bin/id", "-un" },
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.kill(io);
    var buffer: [128]u8 = undefined;
    var reader = child.stdout.?.reader(io, &.{});
    const count = try reader.interface.readSliceShort(&buffer);
    const name = try allocator.dupe(u8, std.mem.trimEnd(u8, buffer[0..count], "\r\n"));
    const term = try child.wait(io);
    if (!term.success()) return error.CannotResolveLocalUser;
    return name;
}

fn run(io: Io, argv: []const []const u8) !void {
    var child = try std.process.spawn(io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    });
    const term = try child.wait(io);
    if (!term.success()) return error.PeerSetupFailed;
}

fn readAll(io: Io, stream: Io.net.Stream, destination: []u8) !usize {
    var total: usize = 0;
    while (total < destination.len) {
        var slices: [1][]u8 = .{destination[total..]};
        const result = try io.operate(.{ .net_read = .{
            .socket_handle = stream.socket.handle,
            .data = &slices,
        } });
        const count = (try result.net_read).data_len;
        if (count == 0) break;
        total += count;
    }
    return total;
}

fn writeAll(io: Io, stream: Io.net.Stream, bytes: []const u8) !void {
    var rest = bytes;
    while (rest.len != 0) {
        const result = try io.operate(.{ .net_write = .{
            .socket_handle = stream.socket.handle,
            .header = "",
            .data = &.{rest},
            .splat = 1,
        } });
        const count = try result.net_write;
        if (count == 0) return error.PeerConnectionClosed;
        rest = rest[count..];
    }
}

fn decodeBase64Blob(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    const decoder = std.base64.standard.Decoder;
    const len = try decoder.calcSizeForSlice(text);
    const result = try allocator.alloc(u8, len);
    errdefer allocator.free(result);
    try decoder.decode(result, text);
    return result;
}

fn connectToPeer(io: Io, port: u16) !Io.net.Stream {
    const address: Io.net.IpAddress = try .parse(host, port);
    for (0..250) |_| {
        return address.connect(io, .{ .mode = .stream }) catch |err| switch (err) {
            error.ConnectionRefused => {
                io.sleep(.fromMilliseconds(20), .awake) catch return err;
                continue;
            },
            else => return err,
        };
    }
    return error.OpenSshPeerNeverCameUp;
}

fn freePort(io: Io) !u16 {
    const address: Io.net.IpAddress = try .parse(host, 0);
    var listener = try address.listen(io, .{ .mode = .stream, .reuse_address = true });
    defer listener.deinit(io);
    return listener.socket.address.getPort();
}

test "local OpenSSH peer completes a strict XSH transport handshake" {
    const io = testing.io;
    const allocator = testing.allocator;
    const username = try localUser(io, allocator);
    defer allocator.free(username);
    const sshd_path = "/usr/sbin/sshd";
    const keygen_path = "/usr/bin/ssh-keygen";
    for ([_][]const u8{ sshd_path, keygen_path }) |tool| {
        var file = std.Io.Dir.openFileAbsolute(io, tool, .{}) catch {
            std.debug.print("skip: no local OpenSSH tool at {s}\n", .{tool});
            return;
        };
        file.close(io);
    }

    try std.Io.Dir.cwd().deleteTree(io, dir);
    try std.Io.Dir.cwd().createDirPath(io, dir);
    defer std.Io.Dir.cwd().deleteTree(io, dir) catch {};
    const absolute = try std.Io.Dir.cwd().realPathFileAlloc(io, dir, allocator);
    defer allocator.free(absolute);

    const host_key = try std.fmt.allocPrint(allocator, "{s}/host_ed25519", .{absolute});
    defer allocator.free(host_key);
    const user_key = try std.fmt.allocPrint(allocator, "{s}/user_ed25519", .{absolute});
    defer allocator.free(user_key);
    const config_path = try std.fmt.allocPrint(allocator, "{s}/sshd_config", .{absolute});
    defer allocator.free(config_path);
    const pid_path = try std.fmt.allocPrint(allocator, "{s}/sshd.pid", .{absolute});
    defer allocator.free(pid_path);

    try run(io, &.{ keygen_path, "-q", "-t", "ed25519", "-N", "", "-f", host_key });
    try run(io, &.{ keygen_path, "-q", "-t", "ed25519", "-N", "", "-f", user_key });

    const host_pub_path = try std.fmt.allocPrint(allocator, "{s}.pub", .{host_key});
    defer allocator.free(host_pub_path);
    const pub_text = try std.Io.Dir.cwd().readFileAlloc(io, host_pub_path, allocator, .limited(4096));
    defer allocator.free(pub_text);
    var fields = std.mem.tokenizeAny(u8, pub_text, " \t\r\n");
    _ = fields.next().?;
    const expected_host_blob = try decodeBase64Blob(allocator, fields.next().?);
    defer allocator.free(expected_host_blob);

    const user_pub_path = try std.fmt.allocPrint(allocator, "{s}.pub", .{user_key});
    defer allocator.free(user_pub_path);
    const user_pub = try std.Io.Dir.cwd().readFileAlloc(io, user_pub_path, allocator, .limited(4096));
    defer allocator.free(user_pub);
    const authorized_path = try std.fmt.allocPrint(allocator, "{s}/authorized_keys", .{absolute});
    defer allocator.free(authorized_path);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = authorized_path, .data = user_pub });

    const port = try freePort(io);
    const config = try std.fmt.allocPrint(allocator,
        \\Port {d}
        \\ListenAddress 127.0.0.1
        \\HostKey {s}
        \\PidFile {s}
        \\AuthorizedKeysFile {s}
        \\PubkeyAuthentication yes
        \\PasswordAuthentication no
        \\KbdInteractiveAuthentication no
        \\StrictModes no
        \\UsePAM no
        \\LogLevel ERROR
        \\KexAlgorithms mlkem768x25519-sha256,curve25519-sha256
        \\HostKeyAlgorithms ssh-ed25519
        \\Ciphers aes256-gcm@openssh.com,chacha20-poly1305@openssh.com,aes128-gcm@openssh.com
        \\Subsystem sftp /usr/libexec/sftp-server
        \\
    , .{ port, host_key, pid_path, authorized_path });
    defer allocator.free(config);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = config_path, .data = config });

    var daemon = try std.process.spawn(io, .{
        .argv = &.{ sshd_path, "-D", "-e", "-f", config_path },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    });
    defer daemon.kill(io);

    const stream = try connectToPeer(io, port);
    defer stream.close(io);

    const private_key = try std.Io.Dir.cwd().readFileAlloc(io, user_key, allocator, .limited(64 * 1024));
    defer allocator.free(private_key);

    var prng = std.Random.DefaultPrng.init(4407);
    var client = try ssh.SshzClient.init(prng.random(), username, allocator);
    defer client.deinit();
    try client.setPrivateKey(private_key);

    var connected = false;
    var host_key_verified = false;
    var scratch: [65536]u8 = undefined;
    var steps: usize = 0;
    while (steps < 4000) : (steps += 1) {
        if (connected) break;
        const event = client.getNextEvent() catch {
            io.sleep(.fromMilliseconds(1), .awake) catch {};
            continue;
        };
        switch (event) {
            .ReadyToProduce => {
                const bytes = try client.peek(scratch.len);
                try writeAll(io, stream, bytes);
                try client.consumed(bytes.len);
            },
            .ReadyToConsume => |count| {
                const got = try readAll(io, stream, scratch[0..@min(count, scratch.len)]);
                if (got == 0) return error.PeerClosedDuringHandshake;
                try client.write(scratch[0..got]);
            },
            .ReadyToConsumeAndProduce => |counts| {
                const bytes = try client.peek(counts.produce);
                try writeAll(io, stream, bytes);
                try client.consumed(bytes.len);
                const got = try readAll(io, stream, scratch[0..@min(counts.consume, scratch.len)]);
                if (got == 0) return error.PeerClosedDuringHandshake;
                try client.write(scratch[0..got]);
            },
            .Event => |code| switch (code) {
                .CheckHostKey => |info| {
                    if (info.raw_key != null and std.mem.eql(u8, info.raw_key.?, expected_host_blob)) {
                        try client.acceptHostKey();
                        host_key_verified = true;
                    } else {
                        try client.rejectHostKey();
                    }
                },
                .GetPrivateKey => try client.setPrivateKey(private_key),
                .GetKeyPassphrase, .GetAuthPassphrase, .KeyboardInteractive => try client.clearEvent(code),
                .Connected => {
                    connected = true;
                    try client.clearEvent(code);
                },
                .EndSession => |reason| {
                    std.debug.print("openssh peer ended session: {any}\n", .{reason});
                    return error.PeerTerminatedDuringHandshake;
                },
                else => try client.clearEvent(code),
            },
        }
    }

    try std.testing.expect(connected);
    try std.testing.expect(host_key_verified);
    try std.testing.expect(client.session.strict_kex);
    try std.testing.expectEqual(ssh.SignatureAlgorithm.Ed25519, client.session.selected_hostkey_algorithm);
    try std.testing.expect(client.session.selected_encryption_c2s.isAead());
    try std.testing.expect(client.session.selected_encryption_s2c.isAead());
    try std.testing.expectEqual(ssh.CompressionAlgorithm.None, client.session.negotiated_compression_c2s);
}
