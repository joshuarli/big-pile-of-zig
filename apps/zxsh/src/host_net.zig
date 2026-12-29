//! The `net` module's portable surface: the `NetError` family and root-bundle
//! validation. HTTP transfers bind to the same family.
const std = @import("std");
const builtin = @import("builtin");
const trust = @import("trust");
const types = @import("types.zig");

const Variant = struct { name: []const u8, facets: []const []const u8 = &.{} };

/// `NetError`'s variants in XSH's declaration order, with their facets.
const variants = [_]Variant{
    .{ .name = "Hardware" },
    .{ .name = "Dns" },
    .{ .name = "Connect" },
    .{ .name = "ConnectTimeout", .facets = &.{"Timeout"} },
    .{ .name = "Timeout", .facets = &.{"Timeout"} },
    .{ .name = "Tls" },
    .{ .name = "Certificate" },
    .{ .name = "TrustStore" },
    .{ .name = "Credentials" },
    .{ .name = "EmptyReply" },
    .{ .name = "Status" },
    .{ .name = "Redirect" },
    .{ .name = "Unsupported" },
    .{ .name = "Write", .facets = &.{"HostIo"} },
    .{ .name = "Io" },
    .{ .name = "MalformedHead" },
    .{ .name = "HeadTooLarge" },
    .{ .name = "Other" },
};

pub const family_name = "NetError";

/// Intern `NetError`. Every variant carries `message: Str` and `status: Int?`.
pub fn family(table: *types.Table, arena: std.mem.Allocator) error{OutOfMemory}!types.Type {
    const status = try table.optional(arena, .int);
    const payload = try arena.dupe(types.Field, &.{ .{ .name = "message", .ty = .str }, .{ .name = "status", .ty = status } });
    const owned = try arena.alloc(types.ErrorVariant, variants.len);
    for (owned, variants) |*variant, entry| variant.* = .{ .name = entry.name, .fields = payload, .facets = entry.facets };
    return table.errorFamily(arena, .{ .module = null, .name = family_name, .variants = owned });
}

pub fn isFamily(candidate: types.ErrorFamily) bool {
    return candidate.module == null and std.mem.eql(u8, candidate.name, family_name);
}

pub fn matchesFamily(view: anytype, candidate: types.ErrorFamily) bool {
    if (!isFamily(candidate) or candidate.variants.len != variants.len) return false;
    for (candidate.variants, variants) |actual, expected| {
        if (!std.mem.eql(u8, actual.name, expected.name) or actual.implicit_message or actual.facets.len != expected.facets.len) return false;
        for (actual.facets, expected.facets) |a, b| if (!std.mem.eql(u8, a, b)) return false;
        const fields = actual.fields;
        if (fields.len != 2 or !std.mem.eql(u8, fields[0].name, "message") or fields[0].ty != .str or !std.mem.eql(u8, fields[1].name, "status")) return false;
        const status = view.desc(fields[1].ty);
        if (status != .optional or status.optional != .int) return false;
    }
    return true;
}

test "network host results require the complete NetError payload" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var table = try types.Table.init(arena.allocator());
    const ty = try family(&table, arena.allocator());
    var candidate = table.desc(ty).error_family;
    try std.testing.expect(matchesFamily(table.view(), candidate));
    const changed = try arena.allocator().dupe(types.ErrorVariant, candidate.variants);
    changed[variantIndex("Io")].fields = &.{.{ .name = "message", .ty = .str }};
    candidate.variants = changed;
    try std.testing.expect(!matchesFamily(table.view(), candidate));
}

pub fn variantIndex(comptime name: []const u8) u32 {
    inline for (variants, 0..) |variant, index| {
        if (comptime std.mem.eql(u8, variant.name, name)) return index;
    }
    @compileError("not a NetError variant: " ++ name);
}

pub fn variantNamed(name: []const u8) u32 {
    for (variants, 0..) |variant, index| {
        if (std.mem.eql(u8, variant.name, name)) return @intCast(index);
    }
    return variantIndex("Other");
}

/// The error kind XSH reports for an unusable trust store.
pub const trust_store_kind = "net-ca-certificate";

/// Validate a PEM root bundle as `net.validate_root_bundle` does. Returns
/// null when it is accepted, or XSH's message, which the caller frees with `gpa`.
pub fn rootBundleRejection(gpa: std.mem.Allocator, pem: []const u8) error{OutOfMemory}!?[]u8 {
    const rejection = try trust.bundle.check(gpa, pem) orelse return null;
    var message: std.Io.Writer.Allocating = .init(gpa);
    defer message.deinit();
    rejection.format(&message.writer) catch return error.OutOfMemory;
    const owned = try message.toOwnedSlice();
    return owned;
}

/// Which directions of a connection a shutdown ends, in the order XSH declares
/// `net.Shutdown`.
pub const Shutdown = enum { Read, Write, Both };

/// The TLS protocol version a server is limited to, in the order XSH declares `net.TlsVersion`.
pub const TlsVersion = enum { Tls12, Tls13 };

pub const LinuxSocket = struct {
    const linux = std.os.linux;

    pub fn openNetlink(protocol: u32, groups: u32) usize {
        const result = open(linux.AF.NETLINK, linux.SOCK.RAW, protocol);
        if (linux.errno(result) != .SUCCESS) return result;
        const fd: i32 = @intCast(result);
        const address: linux.sockaddr.nl = .{ .pid = 0, .groups = groups };
        const bound = linux.bind(fd, @ptrCast(&address), @sizeOf(linux.sockaddr.nl));
        if (linux.errno(bound) == .SUCCESS) return result;
        _ = linux.close(fd);
        return bound;
    }

    const netlink = @import("sys").linux.netlink;
    var next_sequence = std.atomic.Value(u32).init(1);
    pub const Reply = union(enum) { messages: []const netlink.Message, errno: std.posix.E };

    /// Unlike the strict peer collector, XSH skips unrelated multicast messages
    /// and returns the exact kernel errno. All reply storage belongs to scratch.
    pub fn exchange(scratch: std.mem.Allocator, io: std.Io, fd: i32, kind: u16, flags: u16, data: []const u8, sequence: u32, timeout_ms: u64) error{OutOfMemory}!Reply {
        if (data.len > netlink.max_datagram) return .{ .errno = .MSGSIZE };
        const seq = if (sequence == 0) @max(1, next_sequence.fetchAdd(1, .monotonic)) else sequence;
        const frame = try scratch.alloc(u8, netlink.header_len + data.len);
        netlink.encodeHeader(frame, kind, flags, seq, 0, data.len) catch return .{ .errno = .MSGSIZE };
        @memcpy(frame[netlink.header_len..], data);
        const kernel: linux.sockaddr.nl = .{ .pid = 0, .groups = 0 };
        while (true) {
            const sent = linux.sendto(fd, frame.ptr, frame.len, linux.MSG.NOSIGNAL, @ptrCast(&kernel), @sizeOf(linux.sockaddr.nl));
            switch (linux.errno(sent)) {
                .SUCCESS => break,
                .INTR => continue,
                else => |code| return .{ .errno = code },
            }
        }
        const started = std.Io.Clock.Timestamp.now(io, .awake);
        var replies: std.ArrayList(netlink.Message) = .empty;
        var buffer: std.ArrayList(u8) = .empty;
        var budget: usize = max_receive;
        while (true) {
            const elapsed = started.durationTo(.now(io, .awake)).raw.toMilliseconds();
            const remaining = timeout_ms -| @as(u64, @intCast(@max(0, elapsed)));
            var poll_fd: std.posix.pollfd = .{ .fd = fd, .events = std.posix.POLL.IN, .revents = 0 };
            const ready = std.c.poll(@ptrCast(&poll_fd), 1, @intCast(@min(remaining, std.math.maxInt(i32))));
            if (ready == 0) return .{ .errno = .TIMEDOUT };
            if (ready < 0) {
                const code = std.c.errno(ready);
                if (code == .INTR) continue;
                return .{ .errno = code };
            }
            var probe: [1]u8 = undefined;
            const size = linux.recvfrom(fd, &probe, 1, linux.MSG.PEEK | linux.MSG.TRUNC | linux.MSG.DONTWAIT, null, null);
            if (linux.errno(size) == .INTR) continue;
            if (linux.errno(size) != .SUCCESS) return .{ .errno = linux.errno(size) };
            if (size == 0) return .{ .errno = .BADMSG };
            if (size > netlink.max_datagram or size > budget) return .{ .errno = .MSGSIZE };
            try buffer.resize(scratch, size);
            const n = linux.recvfrom(fd, buffer.items.ptr, size, linux.MSG.TRUNC | linux.MSG.DONTWAIT, null, null);
            if (linux.errno(n) == .INTR) continue;
            if (linux.errno(n) != .SUCCESS) return .{ .errno = linux.errno(n) };
            if (n > size) return .{ .errno = .MSGSIZE };
            if (n == 0) return .{ .errno = .BADMSG };
            budget -= n;
            const messages = netlink.decodeMessages(scratch, buffer.items[0..n], @divFloor(n, netlink.header_len) + 1) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return .{ .errno = .BADMSG },
            };
            var finished = false;
            for (messages) |message| {
                const header = message.header;
                const body = message.payload;
                if (header.seq != seq or header.kind == netlink.constants.value("NLMSG_NOOP").?) continue;
                if (header.kind == netlink.constants.value("NLMSG_DONE").? or header.kind == netlink.constants.value("NLMSG_ERROR").?) {
                    if (body.len >= 4) {
                        const status = std.mem.readInt(i32, body[0..4], .little);
                        if (status > 0 or status < -std.math.maxInt(u16)) return .{ .errno = .BADMSG };
                        if (status < 0) {
                            const code: u16 = @intCast(-status);
                            return .{ .errno = @fromBackingInt(@intCast(code)) };
                        }
                    } else if (body.len != 0 or header.kind == netlink.constants.value("NLMSG_ERROR").?) return .{ .errno = .BADMSG };
                    finished = true;
                } else {
                    const multi: u16 = @intCast(netlink.constants.value("NLM_F_MULTI").?);
                    const ack: u16 = @intCast(netlink.constants.value("NLM_F_ACK").?);
                    if (header.flags & multi == 0 and flags & ack == 0) finished = true;
                    try replies.append(scratch, message);
                }
            }
            if (finished) return .{ .messages = replies.items };
            if (remaining == 0) return .{ .errno = .TIMEDOUT };
        }
    }
    const ip = std.Io.net;
    const endian = builtin.cpu.arch.endian();
    pub const max_receive = 64 * 1024 * 1024;
    pub const max_option = 64 * 1024;

    pub const Address = struct {
        storage: [128]u8 align(8) = @splat(0),
        len: linux.socklen_t = 0,

        pub fn raw(data: []const u8) Address {
            var result: Address = .{ .len = @intCast(data.len) };
            @memcpy(result.storage[0..data.len], data);
            return result;
        }

        pub fn ipv4(host: []const u8, port: u16) !Address {
            const addr = try ip.Ip4Address.parse(host, port);
            return raw(std.mem.asBytes(&linux.sockaddr.in{
                .port = std.mem.nativeToBig(u16, port),
                .addr = @bitCast(addr.bytes),
            }));
        }

        pub fn ipv6(host: []const u8, port: u16, scope: u32) !Address {
            const addr = try ip.Ip6Address.parse(host, port);
            return raw(std.mem.asBytes(&linux.sockaddr.in6{
                .port = std.mem.nativeToBig(u16, port),
                .flowinfo = 0,
                .addr = addr.bytes,
                .scope_id = scope,
            }));
        }

        pub fn unix(host: []const u8) !Address {
            const abstract = std.mem.startsWith(u8, host, "@");
            const path = host[@intFromBool(abstract)..];
            if (path.len >= 108 or std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidName;
            var result: Address = .{ .len = @intCast(3 + path.len) };
            std.mem.writeInt(u16, result.storage[0..2], linux.AF.UNIX, endian);
            const start: usize = if (abstract) 3 else 2;
            @memcpy(result.storage[start..][0..path.len], path);
            return result;
        }

        pub fn netlink(port: u32, scope: u32) Address {
            var result: Address = .{ .len = 12 };
            std.mem.writeInt(u16, result.storage[0..2], linux.AF.NETLINK, endian);
            std.mem.writeInt(u32, result.storage[4..8], port, endian);
            std.mem.writeInt(u32, result.storage[8..12], scope, endian);
            return result;
        }

        pub fn family(address: *const Address) u16 {
            return std.mem.readInt(u16, address.storage[0..2], endian);
        }

        /// As a URL writes a host and port: `127.0.0.1:80`, `[::1]:80`.
        pub fn text(address: *const Address, scratch: std.mem.Allocator) error{OutOfMemory}![]const u8 {
            const fields = try address.decode(scratch);
            const six = address.family() == linux.AF.INET6;
            return std.fmt.allocPrint(scratch, "{s}{s}{s}:{d}", .{ if (six) "[" else "", fields.address, if (six) "]" else "", fields.port });
        }

        pub fn bytes(address: *const Address) []const u8 {
            return address.storage[0..@min(address.len, address.storage.len)];
        }

        pub const Fields = struct {
            family: []const u8,
            address: []const u8 = "",
            port: u32 = 0,
            scope: u32 = 0,
        };

        pub fn decode(address: *const Address, scratch: std.mem.Allocator) error{OutOfMemory}!Fields {
            const data = address.bytes();
            const domain = if (data.len < 2) linux.AF.UNSPEC else std.mem.readInt(u16, data[0..2], endian);
            switch (domain) {
                linux.AF.INET => if (data.len >= 8) return .{
                    .family = "inet",
                    .address = try std.fmt.allocPrint(scratch, "{d}.{d}.{d}.{d}", .{ data[4], data[5], data[6], data[7] }),
                    .port = std.mem.readInt(u16, data[2..4], .big),
                },
                linux.AF.INET6 => if (data.len >= 24) return .{
                    .family = "inet6",
                    .address = try std.fmt.allocPrint(scratch, "{f}", .{ip.Ip6Address.Unresolved{ .bytes = data[8..24].*, .interface_name = null }}),
                    .port = std.mem.readInt(u16, data[2..4], .big),
                    .scope = if (data.len >= 28) std.mem.readInt(u32, data[24..28], endian) else 0,
                },
                linux.AF.UNIX => return .{
                    .family = "unix",
                    .address = if (data.len == 2) "" else if (data[2] == 0)
                        try std.mem.concat(scratch, u8, &.{ "@", data[3..] })
                    else
                        std.mem.sliceTo(data[2..], 0),
                },
                linux.AF.NETLINK => if (data.len >= 12) return .{
                    .family = "netlink",
                    .port = std.mem.readInt(u32, data[4..8], endian),
                    .scope = std.mem.readInt(u32, data[8..12], endian),
                },
                linux.AF.PACKET => return .{ .family = "packet" },
                linux.AF.UNSPEC => return .{ .family = "unspec" },
                else => {},
            }
            return .{ .family = try std.fmt.allocPrint(scratch, "{d}", .{domain}) };
        }

        fn ptr(address: *Address) *linux.sockaddr {
            return @ptrCast(&address.storage);
        }

        fn constPtr(address: *const Address) *const linux.sockaddr {
            return @ptrCast(&address.storage);
        }
    };

    pub fn open(domain: u16, kind: u32, protocol: u32) usize {
        return linux.socket(domain, kind | linux.SOCK.CLOEXEC, protocol);
    }

    pub fn bindOrConnect(fd: i32, address: *const Address, connect: bool) usize {
        return if (connect) linux.connect(fd, address.constPtr(), address.len) else linux.bind(fd, address.constPtr(), address.len);
    }

    pub fn listen(fd: i32, backlog: i32) usize {
        return linux.listen(fd, @bitCast(backlog));
    }

    pub fn shutdown(fd: i32, how: i32) usize {
        return linux.shutdown(fd, how);
    }

    pub fn name(fd: i32, peer: bool, address: *Address) usize {
        address.len = @sizeOf(@TypeOf(address.storage));
        return if (peer) linux.getpeername(fd, address.ptr(), &address.len) else linux.getsockname(fd, address.ptr(), &address.len);
    }

    pub fn accept(fd: i32, nonblock: bool, address: *Address) usize {
        const flags = linux.SOCK.CLOEXEC | (if (nonblock) @as(u32, linux.SOCK.NONBLOCK) else 0);
        while (true) {
            address.len = @sizeOf(@TypeOf(address.storage));
            const status = linux.accept4(fd, address.ptr(), &address.len, flags);
            if (linux.errno(status) != .INTR) return status;
        }
    }

    pub const max_rights = 253;
    pub const ControlSend = union(enum) { sent: usize, errno: std.posix.E };

    /// Sends over a Unix socket with a copy of each of `rights` and, on
    /// request, the identity of the caller. The descriptors stay the caller's.
    pub fn sendControl(fd: i32, data: []const u8, address: ?*const Address, flags: u32, rights: []const i32, credentials: bool) ControlSend {
        var pinned: [max_rights + 1]i32 = undefined;
        var held: usize = 0;
        defer for (pinned[0..held]) |copy| {
            _ = linux.close(copy);
        };
        // Copies keep a worker's close from changing what goes out. One that
        // took a number of the list means that this number was closed.
        for (0..rights.len + 1) |index| {
            const source = if (index == 0) fd else rights[index - 1];
            const copy = linux.fcntl(source, linux.F.DUPFD_CLOEXEC, 0);
            if (linux.errno(copy) != .SUCCESS) return .{ .errno = linux.errno(copy) };
            pinned[held] = @intCast(copy);
            held += 1;
            if (pinned[held - 1] == fd or std.mem.indexOfScalar(i32, rights, pinned[held - 1]) != null) return .{ .errno = .BADF };
        }
        var domain: i32 = undefined;
        var size: linux.socklen_t = @sizeOf(i32);
        const asked = linux.errno(linux.getsockopt(pinned[0], linux.SOL.SOCKET, linux.SO.DOMAIN, @ptrCast(&domain), &size));
        if (asked != .SUCCESS) return .{ .errno = asked };
        if (domain != linux.AF.UNIX) return .{ .errno = .AFNOSUPPORT };

        const Header = extern struct { len: usize, level: i32, kind: i32 };
        const Credentials = extern struct { pid: i32, uid: u32, gid: u32 };
        var control: [1100]u8 align(@alignOf(Header)) = @splat(0);
        var used: usize = 0;
        if (rights.len != 0) {
            const body = std.mem.sliceAsBytes(pinned[1..held]);
            @as(*Header, @ptrCast(&control)).* = .{ .len = @sizeOf(Header) + body.len, .level = linux.SOL.SOCKET, .kind = 1 };
            @memcpy(control[@sizeOf(Header)..][0..body.len], body);
            used = std.mem.alignForward(usize, @sizeOf(Header) + body.len, @alignOf(Header));
        }
        if (credentials) {
            const identity: Credentials = .{ .pid = linux.getpid(), .uid = linux.getuid(), .gid = linux.getgid() };
            @as(*Header, @ptrCast(@alignCast(control[used..].ptr))).* = .{ .len = @sizeOf(Header) + @sizeOf(Credentials), .level = linux.SOL.SOCKET, .kind = 2 };
            @memcpy(control[used + @sizeOf(Header) ..][0..@sizeOf(Credentials)], std.mem.asBytes(&identity));
            used += std.mem.alignForward(usize, @sizeOf(Header) + @sizeOf(Credentials), @alignOf(Header));
        }
        const part = [1]std.posix.iovec_const{.{ .base = data.ptr, .len = data.len }};
        const message: linux.msghdr_const = .{
            .name = if (address) |entry| @ptrCast(&entry.storage) else null,
            .namelen = if (address) |entry| entry.len else 0,
            .iov = &part,
            .iovlen = 1,
            .control = &control,
            .controllen = @intCast(used),
            .flags = 0,
        };
        while (true) {
            const sent = linux.sendmsg(pinned[0], &message, flags | linux.MSG.NOSIGNAL);
            switch (linux.errno(sent)) {
                .SUCCESS => return .{ .sent = sent },
                .INTR => continue,
                else => |code| return .{ .errno = code },
            }
        }
    }

    pub fn send(fd: i32, data: []const u8, address: ?*const Address, flags: u32) usize {
        const buffer: [*]const u8 = if (data.len == 0) "" else data.ptr;
        while (true) {
            const status = linux.sendto(fd, buffer, data.len, flags | linux.MSG.NOSIGNAL, if (address) |addr| addr.constPtr() else null, if (address) |addr| addr.len else 0);
            if (linux.errno(status) != .INTR) return status;
        }
    }

    pub fn setOption(fd: i32, level: i32, option: i32, data: []const u8) usize {
        return linux.setsockopt(fd, level, @bitCast(option), data.ptr, @intCast(data.len));
    }

    pub fn getOption(fd: i32, level: i32, option: i32, data: []u8, len: *linux.socklen_t) usize {
        len.* = @intCast(data.len);
        return linux.getsockopt(fd, level, @bitCast(option), data.ptr, len);
    }

    pub fn setTimeout(fd: i32, option: i32, millis: i64) usize {
        const timeout: linux.timeval = .{
            .sec = std.math.cast(isize, @divTrunc(millis, 1000)) orelse std.math.maxInt(isize),
            .usec = @rem(millis, 1000) * 1000,
        };
        return setOption(fd, linux.SOL.SOCKET, option, std.mem.asBytes(&timeout));
    }

    pub const receive_timeout = linux.SO.RCVTIMEO;
    pub const send_timeout = linux.SO.SNDTIMEO;

    pub const Message = struct {
        address: Address = .{},
        control: [4096]u8 align(@alignOf(usize)) = @splat(0),
        control_len: usize = 0,
        flags: u32 = 0,

        pub fn controls(message: *const Message) Controls {
            return .{ .remaining = message.control[0..message.control_len] };
        }
    };

    pub const Controls = struct {
        remaining: []const u8,

        pub const Entry = struct {
            level: i32,
            kind: i32,
            data: []const u8,

            pub fn isRights(entry: Entry) bool {
                return entry.level == linux.SOL.SOCKET and entry.kind == 1;
            }

            pub fn closeRights(entry: Entry) usize {
                var count: usize = 0;
                while (count < entry.data.len / 4) : (count += 1) {
                    const fd = std.mem.readInt(i32, entry.data[count * 4 ..][0..4], endian);
                    _ = linux.close(fd);
                }
                return count;
            }
        };

        pub fn next(iterator: *Controls) ?Entry {
            const data = iterator.remaining;
            const word = @sizeOf(usize);
            const header = word + 8;
            if (data.len < header) return null;
            const len = std.mem.readInt(usize, data[0..word], endian);
            if (len < header or len > data.len) return null;
            iterator.remaining = data[@min(data.len, std.mem.alignForward(usize, len, word))..];
            return .{
                .level = std.mem.readInt(i32, data[word..][0..4], endian),
                .kind = std.mem.readInt(i32, data[word + 4 ..][0..4], endian),
                .data = data[header..len],
            };
        }
    };

    pub fn receive(fd: i32, data: []u8, flags: u32, message: *Message) usize {
        var kind: [4]u8 = undefined;
        var len: linux.socklen_t = undefined;
        const datagram = linux.errno(getOption(fd, linux.SOL.SOCKET, linux.SO.TYPE, &kind, &len)) == .SUCCESS and
            len == kind.len and std.mem.readInt(i32, &kind, endian) != linux.SOCK.STREAM;
        const recv_flags = flags | linux.MSG.CMSG_CLOEXEC | (if (datagram) @as(u32, linux.MSG.TRUNC) else 0);
        while (true) {
            var buffer: std.posix.iovec = .{ .base = data.ptr, .len = data.len };
            var header: linux.msghdr = .{
                .name = message.address.ptr(),
                .namelen = @sizeOf(@TypeOf(message.address.storage)),
                .iov = @ptrCast(&buffer),
                .iovlen = 1,
                .control = &message.control,
                .controllen = message.control.len,
                .flags = 0,
            };
            const status = linux.recvmsg(fd, &header, recv_flags);
            const code = linux.errno(status);
            if (code == .INTR) continue;
            if (code != .SUCCESS) return status;
            message.address.len = header.namelen;
            message.control_len = @min(header.controllen, message.control.len);
            message.flags = header.flags;
            return if (datagram) status else @min(status, data.len);
        }
    }
};
