//! The HTTP transfers of XSH's `net` module over `http.client.pool`: request
//! validation, redirect replay and credential rules, response records and
//! the error kinds and messages of Rust XSH's `xsh-net` crate at the
//! compatibility target.

const std = @import("std");
const http = @import("http");
const download_proxy = @import("download_proxy.zig");

pub const DownloadProxy = download_proxy.Settings;
const stdx = @import("stdx");
const tls = @import("tls");
const trust = @import("trust");
const types = @import("types.zig");
const host_stat = @import("host_stat.zig");

const Io = std.Io;
const Allocator = std.mem.Allocator;
const Pool = http.client.pool.Pool;
const Deadline = @FieldType(http.client.RequestOptions, "deadline");
/// A hook the transfer consults between blocking steps; false abandons it.
pub const Progress = http.client.transport.Progress;
pub const Phase = http.client.transport.Phase;

pub const Error = error{OutOfMemory};

pub const user_agent = "xsh/0.0.1";
pub const default_max_body_bytes: u64 = 10 * 1024 * 1024;
pub const default_redirects: u64 = 3;

pub const Header = struct { name: []const u8, value: []const u8 };

pub const Failure = struct {
    kind: []const u8,
    message: []const u8,
    /// The HTTP status of a `net-status` failure.
    status: ?u16 = null,
};

/// What a request does with a redirect it will not follow.
pub const RedirectLimit = enum { fail, give_back };

/// Optional phase budgets in milliseconds; null leaves the phase unbounded.
pub const Timeouts = struct {
    total: ?u64 = null,
    dns: ?u64 = null,
    connect: ?u64 = null,
    tls: ?u64 = null,
    headers: ?u64 = null,
    body_idle: ?u64 = null,
};

pub const Request = struct {
    method: []const u8,
    url: []const u8,
    headers: []const Header,
    body: []const u8 = "",
    /// A file whose bytes replace `body` when the transfer is prepared.
    body_file: ?[]const u8 = null,
    timeouts: Timeouts = .{},
    redirects: u64 = default_redirects,
    redirect_limit: RedirectLimit = .fail,
    fail_status: bool = false,
    max_body_bytes: u64 = default_max_body_bytes,
    truncate_body: bool = false,
    transfer: Transfer = .request,
    protocol: Protocol = .http1,
};

/// The protocols a transfer offers through ALPN. XSH's single calls offer
/// only http/1.1; `net.start` and the batches offer h2 too and share one h2
/// connection per origin of their pool.
pub const Protocol = enum { http1, auto };

/// A response whose body its reader takes while the transport is open. The transport stops reading
/// the connection while `max_buffered` unread bytes wait.
pub const Flow = struct {
    io: Io,
    mutex: Io.Mutex = .init,
    changed: Io.Condition = .init,
    head: ?Response = null,
    buffer: std.ArrayList(u8) = .empty,
    taken: usize = 0,
    end: ?union(enum) { done, failure: Failure } = null,

    const max_buffered = 256 * 1024;
    /// How long a waiter blocks before it looks at its deadline and signals again.
    const slice_ns = 20 * std.time.ns_per_ms;

    pub fn deinit(self: *Flow, gpa: Allocator) void {
        self.buffer.deinit(gpa);
        self.* = undefined;
    }

    fn unread(self: *const Flow) usize {
        return self.buffer.items.len - self.taken;
    }

    fn waitSlice(self: *Flow, limit_ns: u64) void {
        self.changed.waitTimeout(self.io, &self.mutex, .{ .duration = .{ .raw = .fromNanoseconds(limit_ns), .clock = .awake } }) catch |err| switch (err) {
            error.Timeout, error.Canceled => {},
        };
    }

    /// Waits at most one slice for the head, which has no body, or the failure in its place.
    pub fn waitHead(self: *Flow) ?Outcome {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.head == null and self.end == null) self.waitSlice(slice_ns);
        if (self.head) |head| return .{ .response = head };
        return switch (self.end orelse return null) {
            .failure => |failure| .{ .failure = failure },
            .done => unreachable,
        };
    }

    pub const Read = union(enum) { bytes: []u8, end, failure: Failure };

    /// Waits at most `limit_ns`, and no longer than a slice, for body bytes and takes those that
    /// arrived, up to `max`. A failure comes after every byte that preceded it.
    pub fn read(self: *Flow, gpa: Allocator, max: usize, limit_ns: u64) error{OutOfMemory}!?Read {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.unread() == 0 and self.end == null and limit_ns != 0) self.waitSlice(@min(limit_ns, slice_ns));
        if (self.unread() == 0) return switch (self.end orelse return null) {
            .done => .end,
            .failure => |failure| .{ .failure = failure },
        };
        const count = @min(max, self.unread());
        const bytes = try gpa.dupe(u8, self.buffer.items[self.taken..][0..count]);
        self.taken += count;
        if (self.taken == self.buffer.items.len) {
            self.buffer.clearRetainingCapacity();
            self.taken = 0;
        }
        self.changed.broadcast(self.io);
        return .{ .bytes = bytes };
    }

    fn publish(self: *Flow, head: Response) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.head = head;
        self.changed.broadcast(self.io);
    }

    /// Records how the transfer ended.
    pub fn finish(self: *Flow, outcome: Outcome) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        self.end = switch (outcome) {
            .response => .done,
            .failure => |failure| .{ .failure = failure },
        };
        self.changed.broadcast(self.io);
    }

    /// Queues `bytes` once the reader has made room; false when the transfer ends first.
    fn push(self: *Flow, gpa: Allocator, exchange: *const Exchange, bytes: []const u8) Error!bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        while (self.unread() >= max_buffered) {
            if (timedOut(exchange)) return false;
            if (exchange.progress) |progress| if (!progress.run(.transfer)) return false;
            self.waitSlice(slice_ns);
        }
        if (self.taken != 0) {
            std.mem.copyForwards(u8, self.buffer.items, self.buffer.items[self.taken..]);
            self.buffer.shrinkRetainingCapacity(self.unread());
            self.taken = 0;
        }
        try self.buffer.appendSlice(gpa, bytes);
        self.changed.broadcast(self.io);
        return true;
    }
};

pub const Transfer = union(enum) {
    /// The body goes to the reader of a flow as it arrives.
    open: *Flow,
    /// The response body goes into the record.
    request,
    /// The response body goes to a file and the record has none.
    download: Download,
    /// The body is the bytes of this source file and the record has none.
    upload: []const u8,
};

pub const Download = struct {
    dest: []const u8,
    atomic: bool,
    overwrite: bool,
};

/// The agent a call selects: its pool name and trust settings.
pub const CallOptions = struct {
    pool: []const u8 = "default",
    tls_verify: bool = true,
    /// Absolute path of an explicit CA bundle.
    ca_certificate: ?[]const u8 = null,
    /// The evaluator's `SSL_CERT_FILE` and `SSL_CERT_DIR`.
    cert_file: ?[]const u8 = null,
    cert_dir: ?[]const u8 = null,
    download_proxy: DownloadProxy = .{},
};

pub const Response = struct {
    status: u16,
    reason: []const u8,
    headers: []const Header,
    /// Null for a download or an upload, whose record has no body.
    body: ?[]const u8,
    truncated: bool,
    bytes: u64,
    url: []const u8,
    effective_url: []const u8,
    redirect_count: u64,
};

pub const Outcome = union(enum) {
    response: Response,
    failure: Failure,
};

/// The `NetError` variant a failure kind belongs to.
pub fn variantName(kind: []const u8) []const u8 {
    const Entry = struct { []const u8, []const []const u8 };
    const table = [_]Entry{
        .{ "Dns", &.{ "dns-not-found", "dns-lookup" } },
        .{ "ConnectTimeout", &.{ "dns-timeout", "net-dns-timeout", "net-connect-timeout" } },
        .{ "Timeout", &.{ "net-timeout", "net-headers-timeout", "net-tls-timeout", "net-body-idle-timeout" } },
        .{ "Connect", &.{ "net-connect", "net-proxy" } },
        .{ "Tls", &.{"net-tls"} },
        .{ "Hardware", &.{"net-hardware"} },
        .{ "Certificate", &.{"net-certificate"} },
        .{ "TrustStore", &.{"net-ca-certificate"} },
        .{ "Credentials", &.{"net-credentials"} },
        .{ "EmptyReply", &.{"net-empty-reply"} },
        .{ "Status", &.{"net-status"} },
        .{ "Redirect", &.{"net-redirect"} },
        .{ "Unsupported", &.{ "net-scheme", "net-method" } },
        .{ "Write", &.{ "net-write", "net-dest", "net-rename" } },
        .{ "Io", &.{ "net-io", "net-closed" } },
        .{ "MalformedHead", &.{"net-malformed-head"} },
        .{ "HeadTooLarge", &.{"net-head-too-large"} },
    };
    for (table) |entry| for (entry[1]) |name| if (std.mem.eql(u8, name, kind)) return entry[0];
    return "Other";
}

const header_fields = [_][]const u8{ "name", "value" };

/// `NetHeader`.
pub fn headerType(table: *types.Table, arena: Allocator) Error!types.Type {
    return (try table.record(arena, &.{ .{ .name = "name", .ty = .str }, .{ .name = "value", .ty = .str } })).?;
}

/// `NetResponse`, with `body` only when `include_body` is set.
pub fn responseType(table: *types.Table, arena: Allocator, include_body: bool) Error!types.Type {
    const headers = try table.list(arena, try headerType(table, arena));
    const transfer_fields = [_]types.Field{
        .{ .name = "bytes", .ty = .int },
        .{ .name = "effective_url", .ty = .str },
        .{ .name = "headers", .ty = headers },
        .{ .name = "reason", .ty = .str },
        .{ .name = "redirect_count", .ty = .int },
        .{ .name = "status", .ty = .int },
        .{ .name = "url", .ty = .str },
    };
    const body = transfer_fields ++ [_]types.Field{ .{ .name = "body", .ty = .bytes }, .{ .name = "truncated", .ty = .bool } };
    return (try table.record(arena, if (include_body) &body else &transfer_fields)).?;
}

pub fn matchesResponse(view: types.RuntimeView, ty: types.Type, include_body: bool) bool {
    const record = view.desc(ty);
    if (record != .record) return false;
    const body = [_][]const u8{ "body", "bytes", "effective_url", "headers", "reason", "redirect_count", "status", "truncated", "url" };
    if (record.record.len != (if (include_body) body.len else body.len - 2)) return false;
    var fields = record.record;
    for (body) |name| {
        const body_field = std.mem.eql(u8, name, "body") or std.mem.eql(u8, name, "truncated");
        if (!include_body and body_field) continue;
        const field = fields[0];
        fields = fields[1..];
        if (!std.mem.eql(u8, name, field.name)) return false;
        if (std.mem.eql(u8, name, "truncated") and field.ty != .bool) return false;
        if (std.mem.eql(u8, name, "headers")) {
            const list = view.desc(field.ty);
            if (list != .list) return false;
            const item = view.desc(list.list);
            if (item != .record or item.record.len != header_fields.len) return false;
            for (header_fields, item.record) |header_name, header_field| {
                if (!std.mem.eql(u8, header_name, header_field.name) or header_field.ty != .str) return false;
            }
        }
    }
    return true;
}

// ---------------------------------------------------------------- URLs

/// XSH's URL split: scheme, host, port and everything after the authority.
pub const Url = struct {
    https: bool,
    host: []const u8,
    port: u16,
    path: []const u8,

    fn defaultPort(self: Url) u16 {
        return if (self.https) 443 else 80;
    }

    /// The authority as XSH writes it: the port only when it is not the default.
    pub fn authority(self: Url, arena: Allocator) Error![]const u8 {
        const bracket = std.mem.findScalar(u8, self.host, ':') != null and !std.mem.startsWith(u8, self.host, "[");
        const host = if (bracket) try arena.print("[{s}]", .{self.host}) else self.host;
        if (self.port == self.defaultPort()) return host;
        return arena.print("{s}:{d}", .{ host, self.port });
    }

    pub fn absolute(self: Url, arena: Allocator) Error![]const u8 {
        return arena.print("{s}://{s}{s}", .{ if (self.https) "https" else "http", try self.authority(arena), self.path });
    }

    fn sameOrigin(self: Url, other: Url) bool {
        return self.https == other.https and self.port == other.port and std.mem.eql(u8, self.host, other.host);
    }
};

pub const ParsedUrl = union(enum) { url: Url, failure: Failure };

fn urlFailure(message: []const u8) ParsedUrl {
    return .{ .failure = .{ .kind = "net-url", .message = message } };
}

/// Rust's `u16` parse, with its error messages.
fn parsePort(text: []const u8) union(enum) { port: u16, message: []const u8 } {
    if (text.len == 0) return .{ .message = "cannot parse integer from empty string" };
    const digits = if (text[0] == '+') text[1..] else text;
    if (digits.len == 0) return .{ .message = "invalid digit found in string" };
    var value: u32 = 0;
    var overflow = false;
    for (digits) |byte| {
        if (byte < '0' or byte > '9') return .{ .message = "invalid digit found in string" };
        if (!overflow) {
            value = value * 10 + (byte - '0');
            if (value > std.math.maxInt(u16)) overflow = true;
        }
    }
    if (overflow) return .{ .message = "number too large to fit in target type" };
    return .{ .port = @intCast(value) };
}

pub fn parseUrl(text: []const u8) ParsedUrl {
    const separator = std.mem.find(u8, text, "://") orelse return urlFailure("URL must include a scheme");
    const scheme = text[0..separator];
    const https = std.mem.eql(u8, scheme, "https");
    if (!https and !std.mem.eql(u8, scheme, "http"))
        return .{ .failure = .{ .kind = "net-scheme", .message = "URL scheme must be http or https" } };
    const rest = text[separator + 3 ..];
    const end = std.mem.findAny(u8, rest, "/?#") orelse rest.len;
    const authority_text = rest[0..end];
    const path = if (end == rest.len) "/" else rest[end..];
    if (authority_text.len == 0) return urlFailure("URL must include a host");
    const default_port: u16 = if (https) 443 else 80;
    if (authority_text[0] == '[') {
        const close = std.mem.findScalar(u8, authority_text, ']') orelse return urlFailure("invalid IPv6 host");
        const host = authority_text[1..close];
        const after = authority_text[close + 1 ..];
        const port: u16 = if (after.len == 0) default_port else if (after[0] == ':') switch (parsePort(after[1..])) {
            .port => |value| value,
            .message => |message| return urlFailure(message),
        } else return urlFailure("invalid URL authority");
        return .{ .url = .{ .https = https, .host = host, .port = port, .path = path } };
    }
    var host = authority_text;
    var port = default_port;
    if (std.mem.findScalarLast(u8, authority_text, ':')) |colon| {
        if (std.mem.findScalar(u8, authority_text[0..colon], ':') == null) {
            host = authority_text[0..colon];
            port = switch (parsePort(authority_text[colon + 1 ..])) {
                .port => |value| value,
                .message => |message| return urlFailure(message),
            };
        }
    }
    if (host.len == 0) return urlFailure("URL must include a host");
    return .{ .url = .{ .https = https, .host = host, .port = port, .path = path } };
}

fn isUploadMethod(method: []const u8) bool {
    for ([_][]const u8{ "POST", "PUT", "PATCH", "DELETE" }) |name| if (std.mem.eql(u8, method, name)) return true;
    return false;
}

fn isRequestMethod(method: []const u8) bool {
    return isUploadMethod(method) or std.mem.eql(u8, method, "GET") or std.mem.eql(u8, method, "HEAD");
}

fn validateHeaders(headers: []const Header) ?Failure {
    for (headers) |header| {
        if (std.mem.trim(u8, header.name, " \t\r\n\x0b\x0c").len == 0) return .{ .kind = "net-header", .message = "header name cannot be empty" };
    }
    return null;
}

/// The checks Rust XSH makes before any transport work, in its order.
pub fn validateRequest(method: []const u8, url: []const u8, headers: []const Header, upload: bool) ?Failure {
    switch (parseUrl(url)) {
        .failure => |failure| return failure,
        .url => {},
    }
    if (!(if (upload) isUploadMethod(method) else isRequestMethod(method))) return .{ .kind = "net-method", .message = "unsupported HTTP method" };
    return validateHeaders(headers);
}

pub fn validateDownload(url: []const u8, headers: []const Header) ?Failure {
    switch (parseUrl(url)) {
        .failure => |failure| return failure,
        .url => {},
    }
    return validateHeaders(headers);
}

fn isTokenByte(byte: u8) bool {
    return switch (byte) {
        'a'...'z', 'A'...'Z', '0'...'9', '!', '#', '$', '%', '&', '\'', '*', '+', '-', '.', '^', '_', '`', '|', '~' => true,
        else => false,
    };
}

/// The checks the HTTP request builder makes on each header.
fn headerFailure(headers: []const Header) ?Failure {
    for (headers) |header| {
        for (header.name) |byte| if (!isTokenByte(byte)) return .{ .kind = "net-request", .message = "invalid HTTP header name" };
        if (header.name.len == 0) return .{ .kind = "net-request", .message = "invalid HTTP header name" };
        for (header.value) |byte| if ((byte < 0x20 and byte != '\t') or byte == 0x7f) return .{ .kind = "net-request", .message = "failed to parse header value" };
    }
    return null;
}

/// A header name as HTTP/1 title case writes it: lowercase, with the first
/// letter and each letter after a dash in upper case.
fn titleCase(arena: Allocator, name: []const u8) Error![]const u8 {
    const out = try arena.alloc(u8, name.len);
    var upper = true;
    for (name, out) |byte, *slot| {
        slot.* = if (upper) std.ascii.toUpper(byte) else std.ascii.toLower(byte);
        upper = byte == '-';
    }
    return out;
}

/// Append `header` to `list` grouped after earlier fields of the same
/// name, as a header map orders a repeated name.
fn appendGrouped(arena: Allocator, list: *std.ArrayList(Header), header: Header) Error!void {
    var index = list.items.len;
    var found = false;
    for (list.items, 0..) |existing, i| {
        if (std.ascii.eqlIgnoreCase(existing.name, header.name)) {
            index = i + 1;
            found = true;
        }
    }
    if (!found) index = list.items.len;
    try list.insert(arena, index, header);
}

fn containsName(headers: []const Header, name: []const u8) bool {
    for (headers) |header| if (std.ascii.eqlIgnoreCase(header.name, name)) return true;
    return false;
}

/// The fields XSH sends: the caller's, grouped by name in title case, then
/// Content-Length for a body, a User-Agent and the Host, each unless present.
fn wireHeaders(arena: Allocator, headers: []const Header, body_len: usize, authority: []const u8) Error![]const Header {
    var list: std.ArrayList(Header) = .empty;
    for (headers) |header| try appendGrouped(arena, &list, .{ .name = try titleCase(arena, header.name), .value = header.value });
    if (body_len != 0 and !containsName(list.items, "content-length"))
        try list.append(arena, .{ .name = "Content-Length", .value = try arena.print("{d}", .{body_len}) });
    if (!containsName(list.items, "user-agent")) try list.append(arena, .{ .name = "User-Agent", .value = user_agent });
    if (!containsName(list.items, "host")) try list.append(arena, .{ .name = "Host", .value = authority });
    return list.items;
}

fn visibleAscii(value: []const u8) bool {
    for (value) |byte| if ((byte < 0x20 and byte != '\t') or byte >= 0x7f) return false;
    return true;
}

/// Response fields as XSH reports them: grouped by name in first-seen order,
/// names in title case, and a value that is not visible ASCII as empty.
/// A server may send any byte above 0x7F. One that is not part of UTF-8 text is shown as `\xNN`.
fn headerText(arena: Allocator, value: []const u8) Error![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < value.len) {
        const length = std.unicode.utf8ByteSequenceLength(value[i]) catch 0;
        if (length != 0 and i + length <= value.len and std.unicode.utf8ValidateSlice(value[i..][0..length])) {
            try text.appendSlice(arena, value[i..][0..length]);
            i += length;
        } else {
            try text.print(arena, "\\x{x:0>2}", .{value[i]});
            i += 1;
        }
    }
    return text.items;
}

fn responseHeaders(arena: Allocator, head: http.Headers) Error![]const Header {
    var list: std.ArrayList(Header) = .empty;
    for (head.items) |field| {
        const value = std.mem.trim(u8, field.value, " \t");
        try appendGrouped(arena, &list, .{
            .name = try titleCase(arena, field.name),
            .value = try headerText(arena, value),
        });
    }
    return list.items;
}

fn findHeader(headers: []const Header, name: []const u8) ?[]const u8 {
    for (headers) |header| if (std.ascii.eqlIgnoreCase(header.name, name)) return header.value;
    return null;
}

/// The canonical reason phrase of a status, or empty for an unnamed one.
pub fn reasonPhrase(status: u16) []const u8 {
    return switch (status) {
        100 => "Continue", 101 => "Switching Protocols", 102 => "Processing", 103 => "Early Hints",
        200 => "OK", 201 => "Created", 202 => "Accepted", 203 => "Non Authoritative Information", 204 => "No Content",
        205 => "Reset Content", 206 => "Partial Content", 207 => "Multi-Status", 208 => "Already Reported", 226 => "IM Used",
        300 => "Multiple Choices", 301 => "Moved Permanently", 302 => "Found", 303 => "See Other", 304 => "Not Modified",
        305 => "Use Proxy", 307 => "Temporary Redirect", 308 => "Permanent Redirect",
        400 => "Bad Request", 401 => "Unauthorized", 402 => "Payment Required", 403 => "Forbidden", 404 => "Not Found",
        405 => "Method Not Allowed", 406 => "Not Acceptable", 407 => "Proxy Authentication Required", 408 => "Request Timeout",
        409 => "Conflict", 410 => "Gone", 411 => "Length Required", 412 => "Precondition Failed", 413 => "Payload Too Large",
        414 => "URI Too Long", 415 => "Unsupported Media Type", 416 => "Range Not Satisfiable", 417 => "Expectation Failed",
        418 => "I'm a teapot", 421 => "Misdirected Request", 422 => "Unprocessable Entity", 423 => "Locked", 424 => "Failed Dependency",
        425 => "Too Early", 426 => "Upgrade Required", 428 => "Precondition Required", 429 => "Too Many Requests",
        431 => "Request Header Fields Too Large", 451 => "Unavailable For Legal Reasons",
        500 => "Internal Server Error", 501 => "Not Implemented", 502 => "Bad Gateway", 503 => "Service Unavailable",
        504 => "Gateway Timeout", 505 => "HTTP Version Not Supported", 506 => "Variant Also Negotiates", 507 => "Insufficient Storage",
        508 => "Loop Detected", 510 => "Not Extended", 511 => "Network Authentication Required",
        else => "",
    };
}

extern "c" fn strerror(errnum: c_int) [*:0]const u8;
extern "c" fn gai_strerror(code: c_int) [*:0]const u8;

fn osMessage(arena: Allocator, code: std.posix.E) Error![]const u8 {
    const number = @intFromEnum(code);
    return arena.print("{s} (os error {d})", .{ std.mem.span(strerror(@intCast(number))), number });
}

const FileRead = union(enum) { bytes: []u8, failure: std.posix.E, irregular };

/// Read a whole file with the OS's own failure codes, which XSH reports.
fn readFile(arena: Allocator, path: []const u8, regular_only: bool) Error!FileRead {
    const c_path = try arena.dupeSentinel(u8, path, 0);
    const flags: std.posix.O = .{ .ACCMODE = .RDONLY, .NONBLOCK = regular_only, .CLOEXEC = true };
    const opened = std.posix.system.open(c_path, flags, @as(std.posix.mode_t, 0));
    if (std.posix.errno(opened) != .SUCCESS) return .{ .failure = std.posix.errno(opened) };
    const fd: std.posix.fd_t = @intCast(opened);
    defer _ = std.posix.system.close(fd);
    if (regular_only) {
        switch (host_stat.descriptor(fd)) {
            .stat => |info| if (!std.posix.S.ISREG(info.mode)) return .irregular,
            .errno => {},
        }
    }
    var bytes: std.ArrayList(u8) = .empty;
    var buffer: [64 * 1024]u8 = undefined;
    while (true) {
        const count = std.posix.system.read(fd, &buffer, buffer.len);
        switch (std.posix.errno(count)) {
            .SUCCESS => {},
            .INTR => continue,
            else => |code| return .{ .failure = code },
        }
        if (count == 0) return .{ .bytes = bytes.items };
        try bytes.appendSlice(arena, buffer[0..@intCast(count)]);
    }
}

/// The source file of a request body or an upload, as `kind` failures.
pub fn readSource(arena: Allocator, path: []const u8, kind: []const u8) Error!union(enum) { bytes: []u8, failure: Failure } {
    return switch (try readFile(arena, path, true)) {
        .bytes => |bytes| .{ .bytes = bytes },
        .failure => |code| .{ .failure = .{ .kind = kind, .message = try osMessage(arena, code) } },
        .irregular => .{ .failure = .{ .kind = kind, .message = "network file must be a regular file" } },
    };
}

fn trustStore(message: []const u8) Failure {
    return .{ .kind = "net-ca-certificate", .message = message };
}

/// The explicit CA bundle a verifying call names must be readable and hold
/// only certificates, whatever the URL's scheme.
pub fn trustFailure(arena: Allocator, options: CallOptions, bundleRejection: *const fn (Allocator, []const u8) Error!?[]u8) Error!?Failure {
    if (!options.tls_verify) return null;
    const path = options.ca_certificate orelse return null;
    const bytes = switch (try readFile(arena, path, false)) {
        .bytes => |bytes| bytes,
        .failure => |code| return trustStore(try arena.print("{s}: {s}", .{ path, try osMessage(arena, code) })),
        .irregular => unreachable,
    };
    const rejection = try bundleRejection(arena, bytes) orelse return null;
    return trustStore(try arena.print("{s}: {s}", .{ path, rejection }));
}

fn nowNs() u64 {
    return @intCast(stdx.time.now(.awake).nanoseconds);
}

fn deadlineAt(ns: ?u64) Deadline {
    const value = ns orelse return .none;
    return .{ .nanoseconds = @min(value, std.math.maxInt(u64) - 1) };
}

/// Threaded installs process-wide SIGIO and SIGPIPE handlers. Overlapping
/// clients must restore them only when the last transport has joined.
const NetworkIo = struct {
    const sync = Io.Threaded.global_single_threaded.io();
    var mutex: Io.Mutex = .init;
    var clients: usize = 0;
    var threaded: Io.Threaded = undefined;

    fn acquire() *Io.Threaded {
        mutex.lockUncancelable(sync);
        defer mutex.unlock(sync);
        if (clients == 0) threaded = .init(std.heap.smp_allocator, .{});
        clients += 1;
        return &threaded;
    }

    fn release() void {
        mutex.lockUncancelable(sync);
        defer mutex.unlock(sync);
        clients -= 1;
        if (clients == 0) threaded.deinit();
    }
};

/// The pools of one evaluator, one per agent: a pool name with its trust
/// settings. Each keeps idle HTTP/1 connections per origin.
pub const Client = struct {
    gpa: Allocator,
    /// The evaluator runs outside a zio task, where zio performs an operation
    /// without its timeout; the pool needs a poll-based Io to honor deadlines.
    threaded: *Io.Threaded,
    agents: std.ArrayList(*Agent) = .empty,
    /// The limits `net.pool` set for a pool name.
    pools: std.ArrayList(NamedPool) = .empty,
    /// Numbers the staging files of this evaluator's downloads.
    next_download: std.atomic.Value(u64) = .init(0),

    pub fn init(gpa: Allocator) Client {
        return .{ .gpa = gpa, .threaded = NetworkIo.acquire() };
    }

    pub fn deinit(self: *Client) void {
        for (self.agents.items) |agent| self.releaseAgent(agent);
        self.agents.deinit(self.gpa);
        for (self.pools.items) |pool| self.gpa.free(pool.name);
        self.pools.deinit(self.gpa);
        NetworkIo.release();
        self.* = undefined;
    }

    pub fn releaseAgent(self: *Client, agent: *Agent) void {
        if (agent.refs.fetchSub(1, .acq_rel) != 1) return;
        agent.pool.deinit();
        agent.auto_pool.deinit();
        agent.policy.guard.deinit();
        agent.roots.deinit(self.gpa);
        if (agent.pem) |pem| self.gpa.free(pem);
        if (agent.trust_failure) |message| self.gpa.free(message);
        agent.download_proxy.deinit(self.gpa);
        self.gpa.free(agent.key);
        self.gpa.destroy(agent);
    }

    /// Sets the limits of the pool `name` and retires its agents, so its
    /// next transfer opens a pool with them.
    pub fn configurePool(self: *Client, name: []const u8, limits: PoolLimits) Error!void {
        for (self.pools.items) |*pool| if (std.mem.eql(u8, pool.name, name)) {
            pool.limits = limits;
            self.retire(name);
            return;
        };
        const owned = try self.gpa.dupe(u8, name);
        errdefer self.gpa.free(owned);
        try self.pools.append(self.gpa, .{ .name = owned, .limits = limits });
        self.retire(name);
    }

    /// Retires the agents of the pool `name`, or of every pool when null.
    pub fn retire(self: *Client, name: ?[]const u8) void {
        var index: usize = 0;
        while (index < self.agents.items.len) {
            const agent = self.agents.items[index];
            const pool = agent.key[0..std.mem.findScalar(u8, agent.key, 0).?];
            if (name != null and !std.mem.eql(u8, pool, name.?)) {
                index += 1;
                continue;
            }
            _ = self.agents.orderedRemove(index);
            self.releaseAgent(agent);
        }
    }

    fn limitsOf(self: *const Client, name: []const u8) PoolLimits {
        for (self.pools.items) |pool| if (std.mem.eql(u8, pool.name, name)) return pool.limits;
        return .{};
    }

    fn agentFor(self: *Client, arena: Allocator, options: CallOptions, bundleRejection: *const fn (Allocator, []const u8) Error!?[]u8) Error!*Agent {
        const key = try self.gpa.print("{s}\x00{}\x00{s}\x00{s}\x00{s}", .{ options.pool, options.tls_verify, options.ca_certificate orelse "", options.cert_file orelse "", options.cert_dir orelse "" });
        errdefer self.gpa.free(key);
        for (self.agents.items) |agent| if (std.mem.eql(u8, agent.key, key) and agent.download_proxy.eql(options.download_proxy)) {
            self.gpa.free(key);
            return agent;
        };
        const agent = try self.gpa.create(Agent);
        errdefer self.gpa.destroy(agent);
        agent.* = .{
            .key = key,
            .pool = undefined,
            .connector = undefined,
            .auto_pool = undefined,
            .auto_connector = undefined,
            .policy = undefined,
        };
        errdefer {
            agent.roots.deinit(self.gpa);
            if (agent.pem) |pem| self.gpa.free(pem);
            if (agent.trust_failure) |message| self.gpa.free(message);
        }
        agent.download_proxy = try options.download_proxy.clone(self.gpa);
        errdefer agent.download_proxy.deinit(self.gpa);
        var config: http.tls.client.Config = .{ .alpn = &.{"http/1.1"}, .offer_tls12 = true };
        if (agent.download_proxy.setting != null) config.dial = .{ .state = &agent.download_proxy, .open = openDownloadRoute };
        if (!options.tls_verify) {
            config.insecure_no_chain_anchor = true;
        } else if (options.ca_certificate) |path| {
            if (try readTrust(arena, path, bundleRejection)) |bytes| agent.pem = try self.gpa.dupe(u8, bytes);
            config.trust = .{ .pem = agent.pem orelse "" };
        } else if (try systemRoots(arena, options, bundleRejection)) |roots| switch (roots) {
            .pem => |bytes| {
                agent.pem = try self.gpa.dupe(u8, bytes);
                config.trust = .{ .pem = agent.pem.? };
            },
            .failure => |message| agent.trust_failure = try self.gpa.dupe(u8, message),
        } else {
            agent.roots.rescan(self.gpa, self.threaded.io(), Io.Clock.real.now(self.threaded.io())) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => agent.trust_failure = try self.gpa.print("platform trust store: {t}", .{err}),
            };
            config.trust = .{ .bundle = &agent.roots };
        }
        config.explicit_anchors = agent.pem != null;
        var paths = std.mem.splitScalar(u8, key, 0);
        _ = paths.next().?;
        _ = paths.next().?;
        const custom = paths.next().?;
        const file = paths.next().?;
        const dirs = paths.rest();
        var settings: trust.Options = .{ .verifier_pem = agent.pem };
        if (agent.pem != null) {
            settings.roots = if (options.ca_certificate != null) .{ .custom = custom } else .{ .system = .{ .file = if (options.cert_file != null) file else null } };
            settings.environment = .{ .cert_dir = if (options.cert_dir != null) dirs else null };
        }
        agent.policy = .{
            .guard = trust.Guard.init(self.gpa, self.threaded.io(), settings) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => unreachable,
            },
            .verify = options.tls_verify,
            .portable = config.explicit_anchors or @import("builtin").os.tag != .macos,
        };
        errdefer agent.policy.guard.deinit();
        config.admission = .{ .context = &agent.policy, .accepts = TrustPolicy.accepts };
        agent.connector = .init(config);
        config.alpn = &http.tls.client.automatic_alpn;
        agent.auto_connector = .init(config);
        const limits = self.limitsOf(options.pool);
        const pool_limits: http.client.pool.Limits = .{ .max_idle_per_origin = limits.max_idle_per_host, .idle_timeout_ns = limits.idle_timeout_ms *| std.time.ns_per_ms };
        agent.pool.init(.{ .allocator = self.gpa, .io = self.threaded.io(), .tls = agent.connector.handle(), .limits = pool_limits }) catch return error.OutOfMemory;
        errdefer agent.pool.deinit();
        agent.auto_pool.init(.{ .allocator = self.gpa, .io = self.threaded.io(), .tls = agent.auto_connector.handle(), .limits = pool_limits }) catch return error.OutOfMemory;
        errdefer agent.auto_pool.deinit();
        try self.agents.append(self.gpa, agent);
        return agent;
    }
};

/// `net.pool`'s limits; a pool it never named has XSH's defaults.
pub const PoolLimits = struct {
    max_idle_per_host: usize = 8,
    idle_timeout_ms: u64 = 90 * std.time.ms_per_s,
};

const NamedPool = struct { name: []u8, limits: PoolLimits };

const TrustPolicy = struct {
    guard: trust.Guard,
    mutex: Io.Mutex = .init,
    verify: bool,
    portable: bool = true,

    fn check(self: *TrustPolicy) Error!?Failure {
        self.mutex.lockUncancelable(self.guard.io);
        defer self.mutex.unlock(self.guard.io);
        self.guard.check() catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.PolicyTooLarge => trustStore("trust policy exceeds 1 MiB"),
            error.DanglingPolicySymlink => trustStore("/etc/laputa/trust-policy: policy target does not exist"),
            error.PolicyUnreadable => trustStore("/etc/laputa/trust-policy: unable to read policy"),
            error.CustomBundleChanged => trustStore("custom CA bundle changed; recreate the network client"),
            error.RootsChanged, error.RootUnreadable => trustStore("TLS trust policy or roots changed; recreate the network client"),
            else => trustStore("malformed Laputa trust policy"),
        };
        return null;
    }

    fn accepts(context: *anyopaque, der: []const u8, anchor: bool) bool {
        const self: *TrustPolicy = @ptrCast(@alignCast(context));
        self.mutex.lockUncancelable(self.guard.io);
        defer self.mutex.unlock(self.guard.io);
        const admission = self.guard.admit() catch return false;
        defer admission.complete();
        if (!anchor or self.portable) {
            admission.checkChain(der, &.{}, self.verify) catch return false;
        }
        admission.finishHandshake() catch return false;
        return true;
    }
};

test "HTTPS policy rejects blocked peer and portable anchor keys" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(path);
    const file = try std.Io.Dir.path.join(testing.allocator, &.{ path, "policy" });
    defer testing.allocator.free(file);
    const cert = "\x30\x0f\x30\x0d\x02\x01\x01\x30\x00\x30\x00\x30\x00\x30\x00\x30\x00";
    const blocked = try trust.spki.digest(cert);
    const bytes = try testing.allocator.print("laputa-trust-policy-v1\ngeneration 1\nblocked-spki-sha256 {s}\n", .{std.fmt.bytesToHex(blocked, .lower)});
    defer testing.allocator.free(bytes);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "policy", .data = bytes });
    var policy: TrustPolicy = .{
        .guard = try trust.Guard.init(testing.allocator, testing.io, .{ .policy_file = file }),
        .verify = true,
    };
    defer policy.guard.deinit();
    try testing.expect(!TrustPolicy.accepts(&policy, cert, false));
    try testing.expect(!TrustPolicy.accepts(&policy, cert, true));
    policy.portable = false;
    try testing.expect(TrustPolicy.accepts(&policy, cert, true));
    try testing.expect(!TrustPolicy.accepts(&policy, cert, false));
}

test "HTTPS policy keeps the first snapshot and refuses disabled verification" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.Io.Dir.path.join(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path, "policy" });
    defer testing.allocator.free(path);
    const installed = "laputa-trust-policy-v1\ngeneration 1\n";
    var policy: TrustPolicy = .{
        .guard = try trust.Guard.init(testing.allocator, testing.io, .{ .policy_file = path }),
        .verify = false,
    };
    defer policy.guard.deinit();
    try testing.expect(TrustPolicy.accepts(&policy, "", false));
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "policy", .data = installed });
    try testing.expect(!TrustPolicy.accepts(&policy, "", false));
    try testing.expectEqualStrings("TLS trust policy or roots changed; recreate the network client", (try policy.check()).?.message);
    var fresh: TrustPolicy = .{
        .guard = try trust.Guard.init(testing.allocator, testing.io, .{ .policy_file = path }),
        .verify = false,
    };
    defer fresh.guard.deinit();
    try testing.expect(!TrustPolicy.accepts(&fresh, "", false));
    fresh.verify = true;
    try testing.expect(TrustPolicy.accepts(&fresh, "", false));
}

/// One pool with the trust its key selects. The connector and the roots it
/// borrows live as long as the pool.
pub const Agent = struct {
    refs: std.atomic.Value(usize) = .init(1),
    key: []u8,
    pool: Pool,
    connector: http.tls.client.Connector,
    /// The pool and connector of transfers that also offer h2.
    auto_pool: Pool,
    auto_connector: http.tls.client.Connector,
    policy: TrustPolicy,
    download_proxy: DownloadProxy = .{},
    roots: http.tls.Bundle = .empty,
    pem: ?[]u8 = null,
    /// Why system trust is unusable; an https request fails with it.
    trust_failure: ?[]u8 = null,

    pub fn retain(self: *Agent) void {
        _ = self.refs.fetchAdd(1, .monotonic);
    }

    /// Why its trust cannot be used now.
    pub fn refusal(self: *Agent, arena: Allocator) Error!?Failure {
        if (try self.policy.check()) |failure| return failure;
        return trustStore(try arena.dupe(u8, self.trust_failure orelse return null));
    }
};

/// Whether a TLS client can ask for the server `name`: an IP address, or a host name of labels
/// with letters, digits, hyphens and underscores.
pub fn isServerName(name: []const u8) bool {
    if (Io.net.IpAddress.parse(name, 0)) |_| return true else |_| {}
    const host = if (std.mem.endsWith(u8, name, ".")) name[0 .. name.len - 1] else name;
    if (host.len == 0 or name.len > 253) return false;
    var labels = std.mem.splitScalar(u8, host, '.');
    var last: []const u8 = "";
    while (labels.next()) |label| {
        if (label.len == 0 or label.len > 63 or label[0] == '-' or label[label.len - 1] == '-') return false;
        for (label) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '-' and byte != '_') return false;
        last = label;
    }
    // A last label of digits is a malformed address.
    return for (last) |byte| {
        if (!std.ascii.isDigit(byte)) break true;
    } else false;
}

/// The explicit bundle's bytes, or null when the call's trust check already
/// reported it.
fn readTrust(arena: Allocator, path: []const u8, bundleRejection: *const fn (Allocator, []const u8) Error!?[]u8) Error!?[]const u8 {
    return switch (try readFile(arena, path, false)) {
        .bytes => |bytes| if (try bundleRejection(arena, bytes) == null) bytes else null,
        .failure, .irregular => null,
    };
}

const SystemRoots = union(enum) { pem: []const u8, failure: []const u8 };

/// XSH's system roots: the bundle `SSL_CERT_FILE` names, or else the first of
/// the system's own, and every regular file in the directories `SSL_CERT_DIR`
/// lists. Each must be readable and hold only certificates. Null selects the
/// platform store.
fn systemRoots(arena: Allocator, options: CallOptions, bundleRejection: *const fn (Allocator, []const u8) Error!?[]u8) Error!?SystemRoots {
    const lists_directories = options.cert_dir != null and @import("builtin").os.tag == .linux;
    if (options.cert_file == null and options.cert_dir == null) return null;
    var pem: std.ArrayList(u8) = .empty;
    const system_file = if (options.cert_file == null and lists_directories) for (trust.system_files) |path| {
        switch (host_stat.at(std.c.AT.FDCWD, try arena.dupeSentinel(u8, path, 0), false)) {
            .stat => break path,
            .errno => |code| if (code != .NOENT) break path,
        }
    } else null else null;
    if (options.cert_file orelse system_file) |path| {
        switch (try rootFile(arena, path, bundleRejection)) {
            .pem => |bytes| try pem.appendSlice(arena, bytes),
            .failure => |message| return .{ .failure = message },
        }
    }
    var directories = std.mem.splitScalar(u8, options.cert_dir orelse "", ':');
    while (if (options.cert_dir != null) directories.next() else null) |directory| {
        var paths: std.ArrayList([]const u8) = .empty;
        const c_directory = try arena.dupeSentinel(u8, directory, 0);
        const handle = std.c.opendir(c_directory) orelse return .{ .failure = try arena.print("{s}: {s}", .{ directory, try osMessage(arena, std.posix.errno(@as(c_int, -1))) }) };
        defer _ = std.c.closedir(handle);
        while (std.c.readdir(handle)) |entry| {
            const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&entry.name)), 0);
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            const path = try std.Io.Dir.path.join(arena, &.{ directory, name });
            const info = switch (host_stat.at(std.c.AT.FDCWD, try arena.dupeSentinel(u8, path, 0), true)) {
                .stat => |info| info,
                .errno => |code| return .{ .failure = try arena.print("{s}: {s}", .{ path, try osMessage(arena, code) }) },
            };
            if (std.posix.S.ISREG(info.mode)) try paths.append(arena, path);
        }
        std.mem.sort([]const u8, paths.items, {}, struct {
            fn lessThan(_: void, left: []const u8, right: []const u8) bool {
                return std.mem.lessThan(u8, left, right);
            }
        }.lessThan);
        for (paths.items) |path| switch (try rootFile(arena, path, bundleRejection)) {
            .pem => |bytes| if (options.cert_file != null or lists_directories) try pem.appendSlice(arena, bytes),
            .failure => |message| return .{ .failure = message },
        };
    }
    if (options.cert_file == null and !lists_directories) return null;
    return .{ .pem = pem.items };
}

fn rootFile(arena: Allocator, path: []const u8, bundleRejection: *const fn (Allocator, []const u8) Error!?[]u8) Error!SystemRoots {
    const bytes = switch (try readFile(arena, path, false)) {
        .bytes => |bytes| bytes,
        .failure => |code| return .{ .failure = try arena.print("{s}: {s}", .{ path, try osMessage(arena, code) }) },
        .irregular => unreachable,
    };
    if (try bundleRejection(arena, bytes)) |rejection| return .{ .failure = try arena.print("{s}: {s}", .{ path, rejection }) };
    return .{ .pem = bytes };
}

const Exchange = struct {
    arena: Allocator,
    timeouts: Timeouts,
    total_deadline: ?u64,
    progress: ?Progress,
};

/// Transport deadlines wait in poll(2), whose millisecond timeout can wake
/// just before the nanosecond deadline it stands for.
const poll_slack_ns = std.time.ns_per_ms;

fn timedOut(exchange: *const Exchange) bool {
    const deadline = exchange.total_deadline orelse return false;
    return nowNs() +| poll_slack_ns >= deadline;
}

/// A phase budget in nanoseconds, or null when the total deadline ends first
/// and so reports the timeout itself.
fn phaseBudget(exchange: *const Exchange, ms: ?u64) ?u64 {
    const budget = (ms orelse return null) *| std.time.ns_per_ms;
    if (exchange.total_deadline) |deadline| if (deadline -| nowNs() <= budget) return null;
    return budget;
}

fn refuse(kind: []const u8, message: []const u8) Failure {
    return .{ .kind = kind, .message = message };
}

pub const request_timeout = Failure{ .kind = "net-timeout", .message = "request timed out" };

fn sendFailure(exchange: *const Exchange, err: anyerror, dial_deadline: ?u64) Error!Failure {
    if (err == error.OutOfMemory) return error.OutOfMemory;
    if (timedOut(exchange)) return request_timeout;
    const code: ?std.posix.E = switch (err) {
        error.ConnectionRefused => .CONNREFUSED,
        error.NetworkUnreachable => .NETUNREACH,
        error.HostUnreachable => .HOSTUNREACH,
        error.AddressFamilyUnsupported => .AFNOSUPPORT,
        else => null,
    };
    if (code) |value| return refuse("net-connect", try osMessage(exchange.arena, value));
    switch (err) {
        error.UnknownHostName, error.InvalidHost, error.NameServerFailure => {
            const status: std.c.EAI = if (err == error.NameServerFailure) .AGAIN else .NONAME;
            return refuse("dns-lookup", try exchange.arena.print("failed to lookup address information: {s}", .{std.mem.span(gai_strerror(@intFromEnum(status)))}));
        },
        error.TimedOut => if (dial_deadline) |deadline| if (nowNs() +| poll_slack_ns >= deadline) {
            if (exchange.timeouts.connect == null) return refuse("net-dns-timeout", "DNS resolution timed out");
            return refuse("net-connect-timeout", "TCP connection establishment timed out");
        },
        else => {},
    }
    return refuse("net-empty-reply", "request dispatch failed");
}

fn bodyFailure(exchange: *const Exchange, response: *http.client.Response, err: anyerror) Error!Failure {
    if (err == error.OutOfMemory) return error.OutOfMemory;
    if (timedOut(exchange)) return request_timeout;
    if (response.body.outcome()) |outcome| if (outcome == .local and outcome.local == .timed_out) {
        if (exchange.timeouts.body_idle != null) return refuse("net-body-idle-timeout", "response body was idle for too long");
        return request_timeout;
    };
    return refuse("net-io", "error reading a body from connection");
}

/// Give the next body read the idle budget from now, as XSH times each body
/// frame, unless the total deadline ends first.
fn armIdle(exchange: *const Exchange, response: *http.client.Response) void {
    const idle = exchange.timeouts.body_idle orelse return;
    const at = if (phaseBudget(exchange, idle)) |budget| nowNs() +| budget else exchange.total_deadline;
    response.body.setDeadline(deadlineAt(at)) catch |err| switch (err) {
        error.DeadlineUnsupported => {},
    };
}

const Chunk = union(enum) { bytes: []u8, end, failure: Failure };

fn readChunk(exchange: *const Exchange, response: *http.client.Response, buffer: []u8) Error!Chunk {
    armIdle(exchange, response);
    var data: [1][]u8 = .{buffer};
    const count = response.body.reader.readVec(&data) catch |err| switch (err) {
        error.EndOfStream => return .end,
        error.ReadFailed => return .{ .failure = try bodyFailure(exchange, response, err) },
    };
    return .{ .bytes = buffer[0..count] };
}

fn bodyLimit(exchange: *const Exchange, limit: u64) Error!Failure {
    return refuse("net-body-limit", try exchange.arena.print("response body exceeds {d} bytes", .{limit}));
}

/// A handshake failure: `NetError.Certificate` when the peer's certificate
/// did not authenticate, `NetError.Tls` otherwise, with XSH's one message.
pub fn tlsFailure(err: anyerror) ?Failure {
    const message = "TLS negotiation or certificate validation failed";
    if (err == error.WrongAlpn) return refuse("net-tls", message);
    inline for (@typeInfo(tls.errors.HandshakeError).error_set.error_names.?) |name| {
        const known = @field(tls.errors.HandshakeError, name);
        if (err == known) return refuse(if (tls.errors.classify(known) == .certificate) "net-certificate" else "net-tls", message);
    }
    return null;
}

const Sent = union(enum) { response: http.client.Response, failure: Failure };

fn openDownloadRoute(
    state: *const anyopaque,
    context: http.client.transport.Context,
    options: http.client.plain.DialOptions,
) anyerror!Io.net.Stream {
    const policy: *const DownloadProxy = @ptrCast(@alignCast(state));
    const setting = policy.selected(context.url.host) orelse return http.client.plain.connectStream(context, options);
    const endpoint = try setting.parse();
    const gpa = context.gpa;
    const auth = try endpoint.authorization(gpa);
    defer if (auth) |value| gpa.free(value);
    var route = context;
    route.proxy = .{ .host = endpoint.host, .port = endpoint.port, .authorization = auth orelse "" };
    return http.client.plain.connectStream(route, options);
}

fn send(pool: *Pool, exchange: *const Exchange, method: []const u8, url: Url, headers: []const Header, body: []const u8, route: DownloadProxy) Error!Sent {
    const arena = exchange.arena;
    if (headerFailure(headers)) |refused| return .{ .failure = refused };
    // Choose the policy again for every URL, including an HTTPS-to-HTTP
    // redirect. The plain pool has no forwarding adapter yet. Refuse such a
    // hop before it reaches the pool or DNS; never dial around a named proxy.
    const selected = route.selectedFor(url.https, url.host);
    const endpoint = if (selected) |setting| blk: {
        if (!url.https) return .{ .failure = refuse("net-proxy", try arena.print("{s}: HTTP download forwarding is not supported", .{setting.name})) };
        break :blk setting.parse() catch |err| {
            const reason = if (err == error.UnsupportedProxy) "names a proxy that is not an http:// proxy" else "is not a valid proxy URL";
            return .{ .failure = refuse("net-proxy", try arena.print("{s} {s}", .{ setting.name, reason })) };
        };
    } else null;
    const authority = try url.authority(arena);
    const all = try wireHeaders(arena, headers, body.len, authority);
    const fields = try arena.alloc(http.Header, all.len);
    for (all, fields) |header, *field| field.* = .{ .name = header.name, .value = header.value };
    const dial_budget: ?u64 = if (exchange.timeouts.connect) |connect| connect else exchange.timeouts.dns;
    var dial_deadline: ?u64 = null;
    if (dial_budget) |budget| {
        const at = nowNs() +| budget *| std.time.ns_per_ms;
        if (exchange.total_deadline == null or at < exchange.total_deadline.?) dial_deadline = at;
    }
    const head_budget = phaseBudget(exchange, exchange.timeouts.headers);
    const head_timeout: stdx.time.OptionalDuration = if (head_budget) |ns| stdx.time.OptionalDuration.init(.fromNanoseconds(ns)) catch .none else .none;
    const handshake_timeout: stdx.time.OptionalDuration = if (exchange.timeouts.tls) |ms|
        stdx.time.OptionalDuration.init(.fromNanoseconds(@min(ms *| std.time.ns_per_ms, std.math.maxInt(u64) - 1))) catch unreachable
    else
        .none;
    const sent_at = nowNs();
    const response = pool.fetch(try url.absolute(arena), .{
        .method = http.Method.parse(method),
        .headers = fields,
        .caller_host = true,
        .body = body,
        .deadline = deadlineAt(exchange.total_deadline),
        .connect_deadline = deadlineAt(dial_deadline),
        .handshake_timeout = handshake_timeout,
        .head_timeout = head_timeout,
        .progress = exchange.progress,
    }) catch |err| {
        if (err == error.HandshakeTimedOut and !timedOut(exchange))
            return .{ .failure = refuse("net-tls-timeout", "TLS negotiation timed out") };
        if (url.https) if (tlsFailure(err)) |refused| return .{ .failure = refused };
        if (head_budget) |ns| if (!timedOut(exchange) and (nowNs() -| sent_at) +| poll_slack_ns >= ns) return .{ .failure = refuse("net-headers-timeout", "request dispatch or response headers timed out") };
        const failure = try sendFailure(exchange, err, dial_deadline);
        if (endpoint) |proxy| {
            if (timedOut(exchange)) return .{ .failure = failure };
            const reason: ?[]const u8 = switch (err) {
                error.TunnelFailed => "did not open a valid HTTP tunnel",
                error.ProxyAuthenticationRequired => "answered HTTP 407 when asked for a tunnel",
                error.TunnelRefused => "refused to open a tunnel",
                error.InvalidProxy => "cannot send proxy credentials when asked for a tunnel",
                else => null,
            };
            const address = try proxy.address(arena);
            if (reason) |problem| {
                const target = try download_proxy.authority(arena, url.host, url.port);
                return .{ .failure = refuse("net-proxy", try arena.print("proxy {s} {s} to {s}", .{ address, problem, target })) };
            }
            return .{ .failure = refuse(failure.kind, try arena.print("proxy {s}: {s}", .{ address, failure.message })) };
        }
        return .{ .failure = failure };
    };
    return .{ .response = response };
}

fn discardBody(exchange: *const Exchange, response: *http.client.Response) Error!?Failure {
    var buffer: [4096]u8 = undefined;
    while (true) switch (try readChunk(exchange, response, &buffer)) {
        .bytes => {},
        .end => break,
        .failure => |refused| {
            response.body.abort();
            return refused;
        },
    };
    response.body.close();
    return null;
}

const CollectedBody = struct { bytes: []const u8, truncated: bool = false };

fn collectBody(exchange: *const Exchange, response: *http.client.Response, limit: u64, truncate: bool) Error!union(enum) { body: CollectedBody, failure: Failure } {
    var bytes: std.ArrayList(u8) = .empty;
    var buffer: [64 * 1024]u8 = undefined;
    while (true) switch (try readChunk(exchange, response, &buffer)) {
        .bytes => |chunk| {
            if (bytes.items.len +| chunk.len > limit) {
                response.body.abort();
                if (truncate) {
                    try bytes.appendSlice(exchange.arena, chunk[0..@intCast(limit - bytes.items.len)]);
                    return .{ .body = .{ .bytes = bytes.items, .truncated = true } };
                }
                return .{ .failure = try bodyLimit(exchange, limit) };
            }
            try bytes.appendSlice(exchange.arena, chunk);
        },
        .end => break,
        .failure => |refused| {
            response.body.abort();
            return .{ .failure = refused };
        },
    };
    response.body.close();
    return .{ .body = .{ .bytes = bytes.items } };
}

/// Hands the body to the reader of `flow` as it arrives.
fn forwardBody(gpa: Allocator, exchange: *const Exchange, response: *http.client.Response, flow: *Flow, limit: u64) Error!?Failure {
    var received: u64 = 0;
    var buffer: [16 * 1024]u8 = undefined;
    while (true) switch (try readChunk(exchange, response, &buffer)) {
        .end => {
            response.body.close();
            return null;
        },
        .failure => |refused| {
            response.body.abort();
            return refused;
        },
        .bytes => |bytes| {
            const kept = bytes[0..@intCast(@min(bytes.len, limit - received))];
            received += kept.len;
            if (!try flow.push(gpa, exchange, kept)) {
                response.body.abort();
                return request_timeout;
            }
            if (kept.len != bytes.len) {
                response.body.abort();
                return try bodyLimit(exchange, limit);
            }
        },
    };
}

fn isRedirect(status: u16) bool {
    return switch (status) {
        301, 302, 303, 307, 308 => true,
        else => false,
    };
}

/// Resolve a Location against the URL it answered, as XSH does: an absolute
/// URL replaces it, a path replaces its path, and anything else replaces the
/// last segment.
fn redirectUrl(arena: Allocator, base: Url, location: []const u8) Error!ParsedUrl {
    if (std.mem.find(u8, location, "://") != null) return parseUrl(location);
    const path = if (std.mem.startsWith(u8, location, "/"))
        location
    else
        try arena.print("{s}/{s}", .{ if (std.mem.findScalarLast(u8, base.path, '/')) |slash| base.path[0..slash] else "", location });
    return parseUrl(try arena.print("{s}://{s}{s}", .{ if (base.https) "https" else "http", try base.authority(arena), path }));
}

fn withoutNames(arena: Allocator, headers: []const Header, names: []const []const u8) Error![]const Header {
    var kept: std.ArrayList(Header) = .empty;
    outer: for (headers) |header| {
        for (names) |name| if (std.ascii.eqlIgnoreCase(header.name, name)) continue :outer;
        try kept.append(arena, header);
    }
    return kept.items;
}

const Step = union(enum) { final, returned, follow: Url, failure: Failure };

fn redirectStep(arena: Allocator, status: u16, location: ?[]const u8, base: Url, followed: u64, request: *const Request) Error!Step {
    if (!isRedirect(status)) return .final;
    const target = location orelse {
        if (request.redirect_limit == .give_back) return .returned;
        return .{ .failure = refuse("net-redirect", "redirect missing Location header") };
    };
    if (followed >= request.redirects) {
        if (request.redirect_limit == .give_back) return .returned;
        return .{ .failure = refuse("net-redirect", "too many redirects") };
    }
    return switch (try redirectUrl(arena, base, target)) {
        .url => |url| .{ .follow = url },
        .failure => |refused| .{ .failure = refused },
    };
}

pub const Prepared = union(enum) { agent: *Agent, failure: Failure };

/// The agent a call's options select, or the trust failure that refuses it.
/// Only the evaluator's thread prepares; transfers may run on others.
pub fn prepare(client: *Client, arena: Allocator, options: CallOptions, bundleRejection: *const fn (Allocator, []const u8) Error!?[]u8) Error!Prepared {
    if (try trustFailure(arena, options, bundleRejection)) |refused| return .{ .failure = refused };
    return .{ .agent = try client.agentFor(arena, options, bundleRejection) };
}

/// The monotonic time a transfer is admitted at, from which its total
/// deadline runs.
pub fn admittedNow() u64 {
    return nowNs();
}

/// Run a request admitted at `accepted` to completion over `agent`,
/// following redirects. Everything returned is allocated in `arena`.
pub fn transfer(client: *Client, agent: *Agent, arena: Allocator, request: Request, accepted: u64, progress: ?Progress) Error!Outcome {
    const pool = switch (request.protocol) {
        .http1 => &agent.pool,
        .auto => &agent.auto_pool,
    };
    var exchange: Exchange = .{
        .arena = arena,
        .timeouts = request.timeouts,
        .total_deadline = if (request.timeouts.total) |ms| accepted +| ms *| std.time.ns_per_ms else null,
        .progress = progress,
    };
    var body = request.body;
    // Proxy credentials must not become an origin header, even when NO_PROXY
    // or a redirect makes the connection direct.
    var headers = if (request.transfer == .download and hasName(request.headers, "proxy-authorization"))
        try withoutNames(arena, request.headers, &.{"proxy-authorization"})
    else
        request.headers;
    var output: ?Output = null;
    defer if (output) |*staged| staged.discard();
    if (request.body_file) |path| switch (try readSource(arena, path, "net-body-file")) {
        .bytes => |bytes| body = bytes,
        .failure => |refused| return .{ .failure = refused },
    };
    switch (request.transfer) {
        .request, .open => {},
        .download => |download| switch (try prepareDestination(client, arena, download, progress)) {
            .output => |prepared| output = prepared,
            .failure => |refused| return .{ .failure = refused },
        },
        .upload => |source| {
            switch (try readSource(arena, source, "net-source")) {
                .bytes => |bytes| body = bytes,
                .failure => |refused| return .{ .failure = refused },
            }
            if (!hasName(headers, "content-length")) {
                const extended = try arena.alloc(Header, headers.len + 1);
                @memcpy(extended[0..headers.len], headers);
                extended[headers.len] = .{ .name = "Content-Length", .value = try arena.print("{d}", .{body.len}) };
                headers = extended;
            }
        },
    }
    if (timedOut(&exchange)) return .{ .failure = request_timeout };
    var url = switch (parseUrl(request.url)) {
        .url => |value| value,
        .failure => |refused| return .{ .failure = refused },
    };
    var method = request.method;
    var followed: u64 = 0;
    while (true) {
        if (url.https) {
            if (try agent.refusal(arena)) |failure| return .{ .failure = failure };
        }
        var response = switch (try send(pool, &exchange, method, url, headers, body, agent.download_proxy)) {
            .response => |value| value,
            .failure => |refused| {
                if (url.https) if (try agent.policy.check()) |failure| return .{ .failure = failure };
                return .{ .failure = refused };
            },
        };
        const status: u16 = @intFromEnum(response.head.status);
        const reason = try responseReason(arena, status, response.head.reason);
        var location: ?[]const u8 = null;
        if (response.head.headers.get("location")) |value| {
            const trimmed = std.mem.trim(u8, value, " \t");
            if (visibleAscii(trimmed)) location = try arena.dupe(u8, trimmed);
        }
        const step = try redirectStep(arena, status, location, url, followed, &request);
        switch (step) {
            .follow => |target| {
                if (try discardBody(&exchange, &response)) |refused| return .{ .failure = refused };
                const rewrite = switch (status) {
                    301, 302 => std.mem.eql(u8, method, "POST"),
                    303 => !std.mem.eql(u8, method, "HEAD") and !std.mem.eql(u8, method, "GET"),
                    else => false,
                };
                if (rewrite) {
                    method = "GET";
                    body = "";
                    headers = try withoutNames(arena, headers, &.{ "content-length", "content-type", "content-encoding", "transfer-encoding" });
                }
                if (!url.sameOrigin(target)) headers = try withoutNames(arena, headers, &.{ "host", "authorization", "proxy-authorization", "cookie" });
                url = target;
                followed += 1;
                continue;
            },
            .failure => |refused| {
                response.body.abort();
                return .{ .failure = refused };
            },
            .final, .returned => {},
        }
        if (request.fail_status and step == .final and (status < 200 or status >= 300)) {
            response.body.abort();
            return .{ .failure = try statusFailure(arena, status, reason) };
        }
        const reported = try responseHeaders(arena, response.head.headers);
        if (request.transfer == .open) {
            const head: Response = .{
                .status = status,
                .reason = reason,
                .headers = reported,
                .body = null,
                .truncated = false,
                .bytes = 0,
                .url = request.url,
                .effective_url = try url.absolute(arena),
                .redirect_count = followed,
            };
            request.transfer.open.publish(head);
            if (try forwardBody(client.gpa, &exchange, &response, request.transfer.open, request.max_body_bytes)) |refused| return .{ .failure = refused };
            return .{ .response = head };
        }
        var collected: CollectedBody = .{ .bytes = "" };
        var bytes: u64 = 0;
        if (output) |*staged| {
            if (try staged.acquire(arena, request.transfer.download.overwrite)) |refused| {
                response.body.abort();
                return .{ .failure = refused };
            }
            switch (try writeBody(&exchange, &response, staged, request.max_body_bytes)) {
                .bytes => |count| bytes = count,
                .failure => |refused| return .{ .failure = refused },
            }
            const download = request.transfer.download;
            if (download.atomic) {
                if (try staged.publish(arena, download.dest, download.overwrite, progress)) |refused| return .{ .failure = refused };
            } else staged.keep();
        } else {
            collected = switch (try collectBody(&exchange, &response, request.max_body_bytes, request.truncate_body)) {
                .body => |value| value,
                .failure => |refused| return .{ .failure = refused },
            };
            bytes = collected.bytes.len;
        }
        return .{ .response = .{
            .status = status,
            .reason = reason,
            .headers = reported,
            .body = if (request.transfer == .request) collected.bytes else null,
            .truncated = collected.truncated,
            .bytes = bytes,
            .url = request.url,
            .effective_url = try url.absolute(arena),
            .redirect_count = followed,
        } };
    }
}

fn statusFailure(arena: Allocator, status: u16, reason: []const u8) Error!Failure {
    const message = if (reason.len == 0)
        try arena.print("HTTP status {d}", .{status})
    else
        try arena.print("HTTP status {d} {s}", .{ status, reason });
    return .{ .kind = "net-status", .message = message, .status = status };
}

/// The phrase the server sent, printable ASCII kept and other bytes escaped
/// as Rust's `escape_ascii` does; the canonical phrase when it sent none.
fn responseReason(arena: Allocator, status: u16, sent: []const u8) Error![]const u8 {
    if (sent.len == 0) return reasonPhrase(status);
    var text: std.ArrayList(u8) = .empty;
    for (sent) |byte| switch (byte) {
        ' '...'~' => try text.append(arena, byte),
        '\t' => try text.appendSlice(arena, "\\t"),
        '\r' => try text.appendSlice(arena, "\\r"),
        '\n' => try text.appendSlice(arena, "\\n"),
        else => try text.print(arena, "\\x{x:0>2}", .{byte}),
    };
    return text.items;
}

test "responseReason keeps the sent phrase, escapes control bytes, and falls back to the canonical one" {
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try std.testing.expectEqualStrings("Not Found", try responseReason(arena, 404, ""));
    try std.testing.expectEqualStrings("", try responseReason(arena, 599, ""));
    try std.testing.expectEqualStrings("Whatever", try responseReason(arena, 500, "Whatever"));
    try std.testing.expectEqualStrings("Asset\\tmissing \\xc3\\xa9", try responseReason(arena, 404, "Asset\tmissing \xc3\xa9"));
}

fn hasName(headers: []const Header, name: []const u8) bool {
    for (headers) |header| if (std.ascii.eqlIgnoreCase(header.name, name)) return true;
    return false;
}

fn writeBody(exchange: *const Exchange, response: *http.client.Response, output: *Output, limit: u64) Error!union(enum) { bytes: u64, failure: Failure } {
    var buffer: [64 * 1024]u8 = undefined;
    var written: u64 = 0;
    while (true) switch (try readChunk(exchange, response, &buffer)) {
        .bytes => |chunk| {
            written +|= chunk.len;
            if (written > limit) {
                response.body.abort();
                return .{ .failure = try bodyLimit(exchange, limit) };
            }
            if (try output.append(exchange.arena, chunk)) |refused| {
                response.body.abort();
                return .{ .failure = refused };
            }
        },
        .end => break,
        .failure => |refused| {
            response.body.abort();
            return .{ .failure = refused };
        },
    };
    response.body.close();
    return .{ .bytes = written };
}

/// The file a download writes: a staging file beside the destination, or the
/// destination itself. One that is not published is removed, as XSH does.
const Output = struct {
    path: [:0]const u8,
    fd: ?std.posix.fd_t,
    removable: bool,
    published: bool = false,

    fn acquire(self: *Output, arena: Allocator, overwrite: bool) Error!?Failure {
        if (self.fd != null) return null;
        const flags: std.posix.O = .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = !overwrite, .NONBLOCK = true, .CLOEXEC = true };
        const opened = std.posix.system.open(self.path, flags, @as(std.posix.mode_t, 0o666));
        if (std.posix.errno(opened) != .SUCCESS) return osRefusal(arena, "net-write", std.posix.errno(opened));
        const fd: std.posix.fd_t = @intCast(opened);
        self.fd = fd;
        const info = switch (host_stat.descriptor(fd)) {
            .stat => |info| info,
            .errno => |code| return osRefusal(arena, "net-write", code),
        };
        if (std.posix.S.ISCHR(info.mode)) {
            const current = std.c.fcntl(fd, std.posix.F.GETFL);
            const nonblock: c_int = @bitCast(std.posix.O{ .NONBLOCK = true });
            if (current < 0 or std.c.fcntl(fd, std.posix.F.SETFL, current & ~nonblock) < 0) return osRefusal(arena, "net-write", std.posix.errno(@as(c_int, -1)));
        } else if (!std.posix.S.ISREG(info.mode)) {
            return refuse("net-write", "download destination must be a regular file or character device");
        } else {
            if (overwrite and std.posix.errno(std.c.ftruncate(fd, 0)) != .SUCCESS) return osRefusal(arena, "net-write", std.posix.errno(@as(c_int, -1)));
            self.removable = true;
        }
        return null;
    }

    fn append(self: *Output, arena: Allocator, data: []const u8) Error!?Failure {
        var rest = data;
        while (rest.len != 0) {
            const count = std.posix.system.write(self.fd.?, rest.ptr, rest.len);
            switch (std.posix.errno(count)) {
                .SUCCESS => {
                    if (count == 0) return refuse("net-write", "write made no progress");
                    rest = rest[@intCast(count)..];
                },
                .INTR => {},
                else => |code| return osRefusal(arena, "net-write", code),
            }
        }
        return null;
    }

    fn publish(self: *Output, arena: Allocator, dest: []const u8, overwrite: bool, progress: ?Progress) Error!?Failure {
        self.close();
        const target = try arena.dupeSentinel(u8, dest, 0);
        if (progress) |hook| if (!hook.run(.transfer)) return refuse("net-write", "download canceled");
        if (overwrite) {
            if (std.posix.errno(std.c.rename(self.path, target)) != .SUCCESS) return osRefusal(arena, "net-rename", std.posix.errno(@as(c_int, -1)));
        } else {
            switch (std.posix.errno(std.c.link(self.path, target))) {
                .SUCCESS => {},
                .EXIST => return refuse("net-dest", "destination exists"),
                else => |code| return osRefusal(arena, "net-rename", code),
            }
            if (std.posix.errno(std.c.unlink(self.path)) != .SUCCESS) return osRefusal(arena, "net-rename", std.posix.errno(@as(c_int, -1)));
        }
        self.keep();
        return null;
    }

    fn keep(self: *Output) void {
        self.published = true;
    }

    fn close(self: *Output) void {
        const fd = self.fd orelse return;
        _ = std.posix.system.close(fd);
        self.fd = null;
    }

    fn discard(self: *Output) void {
        self.close();
        if (self.removable and !self.published) _ = std.c.unlink(self.path);
    }
};

fn osFailure(arena: Allocator, kind: []const u8, code: std.posix.E) Error!Failure {
    return refuse(kind, try osMessage(arena, code));
}

fn osRefusal(arena: Allocator, kind: []const u8, code: std.posix.E) Error!?Failure {
    const refused = try osFailure(arena, kind, code);
    return refused;
}

fn exists(path: [:0]const u8) bool {
    return host_stat.at(std.c.AT.FDCWD, path, true) == .stat;
}

fn isDirectory(path: [:0]const u8) bool {
    return switch (host_stat.at(std.c.AT.FDCWD, path, true)) {
        .stat => |info| std.posix.S.ISDIR(info.mode),
        .errno => false,
    };
}

/// Rust's `fs::create_dir_all`: make the parent first when it is missing, and
/// accept a directory that is already there.
fn createDirAll(arena: Allocator, path: []const u8) Error!?std.posix.E {
    if (path.len == 0) return null;
    const c_path = try arena.dupeSentinel(u8, path, 0);
    switch (std.posix.errno(std.c.mkdir(c_path, 0o777))) {
        .SUCCESS => return null,
        .NOENT => {
            if (std.Io.Dir.path.dirname(path)) |parent| if (try createDirAll(arena, parent)) |code| return code;
            switch (std.posix.errno(std.c.mkdir(c_path, 0o777))) {
                .SUCCESS => return null,
                else => |code| return if (isDirectory(c_path)) null else code,
            }
        },
        else => |code| return if (isDirectory(c_path)) null else code,
    }
}

test "cancellation prevents staging and publishing a completed download" {
    const testing = std.testing;
    var memory = std.heap.ArenaAllocator.init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const path = try std.Io.Dir.path.joinZ(arena, &.{ root, "artifact" });
    const download: Download = .{ .dest = path, .atomic = true, .overwrite = true };
    var client = Client.init(testing.allocator);
    defer client.deinit();
    const stopped: Progress = .{ .context = &client, .step = struct {
        fn stop(_: *anyopaque, _: Phase) bool {
            return false;
        }
    }.stop };
    switch (try prepareDestination(&client, arena, download, stopped)) {
        .failure => |failure| try testing.expectEqualStrings("net-write", failure.kind),
        .output => |value| {
            var unexpected = value;
            unexpected.discard();
            return error.TestUnexpectedResult;
        },
    }
    try testing.expectEqual(@as(u64, 0), client.next_download.load(.monotonic));
    var staged = (try prepareDestination(&client, arena, download, null)).output;
    const temporary = staged.path;
    {
        defer staged.discard();
        try testing.expect(exists(temporary));
        const failure = (try staged.publish(arena, path, true, stopped)).?;
        try testing.expectEqualStrings("net-write", failure.kind);
        try testing.expect(!exists(path));
    }
    try testing.expect(!exists(temporary));
}

fn prepareDestination(client: *Client, arena: Allocator, download: Download, progress: ?Progress) Error!union(enum) { output: Output, failure: Failure } {
    const dest = try arena.dupeSentinel(u8, download.dest, 0);
    if (!download.overwrite and exists(dest)) return .{ .failure = refuse("net-dest", "destination exists") };
    if (std.Io.Dir.path.dirname(download.dest)) |parent| {
        if (try createDirAll(arena, parent)) |code| return .{ .failure = try osFailure(arena, "net-dest", code) };
    }
    if (!download.atomic) return .{ .output = .{ .path = dest, .fd = null, .removable = false } };
    const name = std.Io.Dir.path.basename(download.dest);
    const directory = download.dest[0 .. download.dest.len - name.len];
    while (true) {
        if (progress) |hook| if (!hook.run(.transfer)) return .{ .failure = refuse("net-write", "download canceled") };
        const path = try arena.printSentinel("{s}{s}.tmp.{d}.{d}", .{ directory, if (name.len == 0) "download" else name, std.c.getpid(), client.next_download.fetchAdd(1, .monotonic) }, 0);
        const flags: std.posix.O = .{ .ACCMODE = .WRONLY, .CREAT = true, .EXCL = true, .CLOEXEC = true };
        const opened = std.posix.system.open(path, flags, @as(std.posix.mode_t, 0o666));
        switch (std.posix.errno(opened)) {
            .SUCCESS => return .{ .output = .{ .path = path, .fd = @intCast(opened), .removable = true } },
            .EXIST => continue,
            else => |code| return .{ .failure = try osFailure(arena, "net-write", code) },
        }
    }
}

test "system roots add every directory SSL_CERT_DIR lists" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    const testing = std.testing;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "first", "second" }) |name| {
        try tmp.dir.createDir(testing.io, name, .default_dir);
        try tmp.dir.writeFile(testing.io, .{ .sub_path = try std.Io.Dir.path.join(arena, &.{ name, "root.pem" }), .data = try arena.print("<{s}>", .{name}) });
    }
    const directory = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const accept = struct {
        fn any(_: Allocator, _: []const u8) Error!?[]u8 {
            return null;
        }
    }.any;
    const listed = try arena.print("{s}/first:{s}/second", .{ directory, directory });
    const alone = (try systemRoots(arena, .{ .cert_dir = listed }, accept)).?;
    try testing.expect(std.mem.endsWith(u8, alone.pem, "<first><second>"));
    const file = try std.Io.Dir.path.join(arena, &.{ directory, "first", "root.pem" });
    const both = (try systemRoots(arena, .{ .cert_file = file, .cert_dir = listed }, accept)).?;
    try testing.expectEqualStrings("<first><first><second>", both.pem);
    const missing = try arena.print("{s}/first:{s}/third", .{ directory, directory });
    try testing.expect(std.mem.find(u8, (try systemRoots(arena, .{ .cert_dir = missing }, accept)).?.failure, "third: No such file") != null);
    try testing.expectEqual(@as(?SystemRoots, null), try systemRoots(arena, .{}, accept));
}

test "download proxy refuses a would-proxy HTTP initial or redirected hop before pool admission" {
    const testing = std.testing;
    var storage = std.heap.ArenaAllocator.init(testing.allocator);
    defer storage.deinit();
    const arena = storage.allocator();
    var pool: Pool = undefined;
    try pool.init(.{ .allocator = testing.allocator, .io = testing.io });
    defer pool.deinit();
    const exchange: Exchange = .{ .arena = arena, .timeouts = .{ .total = 10 }, .total_deadline = nowNs() +| 10 * std.time.ns_per_ms, .progress = null };
    const settings: DownloadProxy = .{
        .setting = .{ .name = "HTTPS_PROXY", .value = "http://127.0.0.1:0" },
        .http_setting = .{ .name = "all_proxy", .value = "http://127.0.0.1:0" },
    };
    const origin = parseUrl("https://origin.invalid/").url;
    const direct_request = parseUrl("http://never-dial.invalid/initial").url;
    const redirect = (try redirectUrl(arena, origin, "http://never-dial.invalid/redirected")).url;
    for ([_]Url{ direct_request, redirect }) |url| {
        const sent = try send(&pool, &exchange, "GET", url, &.{}, "", settings);
        try testing.expect(sent == .failure);
        try testing.expectEqualStrings("net-proxy", sent.failure.kind);
        try testing.expectEqualStrings("all_proxy: HTTP download forwarding is not supported", sent.failure.message);
        // A pool bucket is created before a dial. Zero buckets proves that the
        // refused hop reached neither pool admission nor destination DNS.
        try testing.expectEqual(@as(usize, 0), pool.stats().origins);
        try testing.expectEqual(@as(usize, 0), pool.stats().dials);
    }
}
