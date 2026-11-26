//! macOS SecTrust evaluation with dynamically resolved Security symbols.
//!
//! Ported from `pedronaugusto/cloak@cd72aa7` `src/services/macos.zig`. The
//! framework is opened from the system on first use instead of linked, so no
//! SDK is needed. This module applies no policy of its own: the caller decides
//! which anchors are in scope and applies XSH's SPKI policy before calling in.
//!
//! On a non-macOS target every entry point reports `SystemTrustUnavailable`.
//! The portable path is `Guard.roots()` plus the TLS verifier; it is never
//! silently substituted for a native SecTrust decision here.

const std = @import("std");
const builtin = @import("builtin");
const Lock = @import("lock.zig").Lock;

const Cf = *const anyopaque;

pub const Error = error{
    OutOfMemory,
    InvalidReferenceIdentity,
    InvalidValidationTime,
    NativePolicyFailure,
    NativeEvidenceUnavailable,
    ServiceLimit,
    SystemTrustUnavailable,
};

pub const Limits = struct {
    certificates: usize = 16,
    depth: usize = 16,
    receipt_bytes: usize = 64 * 1024,
};

pub const Request = struct {
    /// DER certificates, leaf first. The caller owns the input bytes; the
    /// evaluation copies every byte it keeps.
    chain: []const []const u8,
    /// DNS or IP name passed to the SSL policy. `null` means no name
    /// constraint, which is only appropriate for a caller that checks the
    /// name itself.
    hostname: ?[]const u8 = null,
    /// DER anchors. Empty means the native system anchors; a nonempty set
    /// scopes trust to exactly those anchors, as XSH does for a configured CA
    /// file.
    anchors: []const []const u8 = &.{},
    /// Unix seconds at which the chain is evaluated. The caller owns the
    /// deadline and chooses the validation time.
    validation_time: i64,
    limits: Limits = .{},
};

/// The selected chain. Both slices belong to `alloc` and stay valid until
/// `deinit`; the DER certificates reference `storage`, so callers that keep a
/// certificate beyond `deinit` must copy it.
pub const Result = struct {
    alloc: std.mem.Allocator,
    storage: []u8,
    chain: [][]const u8,

    pub fn deinit(result: *Result) void {
        result.alloc.free(result.chain);
        result.alloc.free(result.storage);
        result.* = undefined;
    }
};

pub fn supportsNativeTrust() bool {
    return builtin.os.tag == .macos;
}

fn over(value: usize, limit: usize) bool {
    return value > limit;
}

fn evaluateUnsupported() Error {
    return error.SystemTrustUnavailable;
}

pub fn evaluate(alloc: std.mem.Allocator, request: Request) Error!Result {
    if (!supportsNativeTrust()) return evaluateUnsupported();
    @setRuntimeSafety(true);
    const now = request.validation_time;
    if (now < -62135596800 or now > 253402300799) return error.InvalidValidationTime;
    if (request.chain.len == 0 or over(request.chain.len, request.limits.certificates))
        return error.ServiceLimit;
    if (request.hostname) |name| {
        if (name.len > 253 or std.mem.indexOfScalar(u8, name, 0) != null)
            return error.InvalidReferenceIdentity;
    }

    const sec = try load();
    const certificates = try array(sec, alloc, request.chain);
    defer sec.CFRelease(certificates);
    const hostname: ?Cf = if (request.hostname) |name| blk: {
        break :blk sec.CFStringCreateWithBytes(
            null,
            name.ptr,
            @intCast(name.len),
            0x08000100,
            0,
        ) orelse return error.OutOfMemory;
    } else null;
    defer if (hostname) |name| sec.CFRelease(name);

    const policy = sec.SecPolicyCreateSSL(1, hostname) orelse return error.NativePolicyFailure;
    defer sec.CFRelease(policy);
    var trust: ?Cf = null;
    if (sec.SecTrustCreateWithCertificates(certificates, policy, &trust) != 0)
        return error.NativePolicyFailure;
    const owner = trust orelse return error.NativePolicyFailure;
    defer sec.CFRelease(owner);

    if (sec.SecTrustSetNetworkFetchAllowed(owner, 0) != 0) return error.NativePolicyFailure;
    var network: u8 = 1;
    if (sec.SecTrustGetNetworkFetchAllowed(owner, &network) != 0 or network != 0)
        return error.NativePolicyFailure;

    const date = sec.CFDateCreate(null, @as(f64, @floatFromInt(now)) - 978307200.0) orelse
        return error.OutOfMemory;
    defer sec.CFRelease(date);
    if (sec.SecTrustSetVerifyDate(owner, date) != 0) return error.NativePolicyFailure;

    if (request.anchors.len != 0) {
        const roots = try array(sec, alloc, request.anchors);
        defer sec.CFRelease(roots);
        if (sec.SecTrustSetAnchorCertificates(owner, roots) != 0 or
            sec.SecTrustSetAnchorCertificatesOnly(owner, 1) != 0)
            return error.NativePolicyFailure;
    }

    var failure: ?Cf = null;
    const success = sec.SecTrustEvaluateWithError(owner, &failure);
    defer if (failure) |error_object| sec.CFRelease(error_object);
    if (success == 0) return error.NativePolicyFailure;

    const chain = sec.SecTrustCopyCertificateChain(owner) orelse
        return error.NativeEvidenceUnavailable;
    defer sec.CFRelease(chain);
    const count = sec.CFArrayGetCount(chain);
    if (count <= 0 or over(@intCast(count), request.limits.depth))
        return error.NativeEvidenceUnavailable;

    const selected: usize = @intCast(count);
    var lengths: usize = 0;
    const buffers = try alloc.alloc(?Cf, selected);
    defer {
        for (buffers) |maybe| if (maybe) |buffer| sec.CFRelease(buffer);
        alloc.free(buffers);
    }
    @memset(buffers, null);
    for (buffers, 0..) |*buffer, index| {
        const cert = sec.CFArrayGetValueAtIndex(chain, @intCast(index)) orelse
            return error.NativeEvidenceUnavailable;
        buffer.* = sec.SecCertificateCopyData(cert) orelse
            return error.NativeEvidenceUnavailable;
        const len = sec.CFDataGetLength(buffer.*.?);
        if (len <= 0 or over(@intCast(len), request.limits.receipt_bytes))
            return error.ServiceLimit;
        lengths = std.math.add(usize, lengths, @intCast(len)) catch return error.ServiceLimit;
    }
    const storage = try alloc.alloc(u8, lengths);
    errdefer alloc.free(storage);
    const owned = try alloc.alloc([]const u8, selected);
    errdefer alloc.free(owned);
    var cursor: usize = 0;
    for (buffers, owned) |maybe, *out| {
        const buffer = maybe.?;
        const ptr = sec.CFDataGetBytePtr(buffer) orelse return error.NativeEvidenceUnavailable;
        const len: usize = @intCast(sec.CFDataGetLength(buffer));
        @memcpy(storage[cursor..][0..len], ptr[0..len]);
        out.* = storage[cursor..][0..len];
        cursor += len;
    }
    return .{ .alloc = alloc, .storage = storage, .chain = owned };
}

fn array(sec: *const Security, alloc: std.mem.Allocator, certificates: []const []const u8) Error!Cf {
    @setRuntimeSafety(true);
    if (certificates.len > std.math.maxInt(isize)) return error.ServiceLimit;
    const refs = try alloc.alloc(Cf, certificates.len);
    defer alloc.free(refs);
    var count: usize = 0;
    defer for (refs[0..count]) |ref| sec.CFRelease(ref);
    for (certificates, refs) |der, *ref| {
        if (der.len > std.math.maxInt(isize)) return error.ServiceLimit;
        const data = sec.CFDataCreate(null, der.ptr, @intCast(der.len)) orelse
            return error.OutOfMemory;
        defer sec.CFRelease(data);
        ref.* = sec.SecCertificateCreateWithData(null, data) orelse
            return error.NativePolicyFailure;
        count += 1;
    }
    return sec.CFArrayCreate(null, refs.ptr, @intCast(refs.len), sec.kCFTypeArrayCallBacks) orelse
        return error.OutOfMemory;
}

pub const ArrayCallbacks = extern struct {
    version: isize,
    retain: ?*const anyopaque,
    release: ?*const anyopaque,
    description: ?*const anyopaque,
    equal: ?*const anyopaque,
};

/// One symbol per field: the name is the OS symbol's name and the type is its
/// declaration. CoreFoundation symbols resolve through Security, which links
/// CoreFoundation.
pub const Security = struct {
    kCFTypeArrayCallBacks: *const ArrayCallbacks,
    CFArrayCreate: *const fn (?Cf, [*]const Cf, isize, *const ArrayCallbacks) callconv(.c) ?Cf,
    CFArrayGetCount: *const fn (Cf) callconv(.c) isize,
    CFArrayGetValueAtIndex: *const fn (Cf, isize) callconv(.c) ?Cf,
    CFDataCreate: *const fn (?Cf, [*]const u8, isize) callconv(.c) ?Cf,
    CFDataGetLength: *const fn (Cf) callconv(.c) isize,
    CFDataGetBytePtr: *const fn (Cf) callconv(.c) ?[*]const u8,
    CFStringCreateWithBytes: *const fn (?Cf, [*]const u8, isize, u32, u8) callconv(.c) ?Cf,
    CFDateCreate: *const fn (?Cf, f64) callconv(.c) ?Cf,
    CFRelease: *const fn (Cf) callconv(.c) void,
    SecCertificateCreateWithData: *const fn (?Cf, Cf) callconv(.c) ?Cf,
    SecCertificateCopyData: *const fn (Cf) callconv(.c) ?Cf,
    SecPolicyCreateSSL: *const fn (u8, ?Cf) callconv(.c) ?Cf,
    SecTrustCreateWithCertificates: *const fn (Cf, Cf, *?Cf) callconv(.c) i32,
    SecTrustSetNetworkFetchAllowed: *const fn (Cf, u8) callconv(.c) i32,
    SecTrustGetNetworkFetchAllowed: *const fn (Cf, *u8) callconv(.c) i32,
    SecTrustSetVerifyDate: *const fn (Cf, Cf) callconv(.c) i32,
    SecTrustSetAnchorCertificates: *const fn (Cf, Cf) callconv(.c) i32,
    SecTrustSetAnchorCertificatesOnly: *const fn (Cf, u8) callconv(.c) i32,
    SecTrustEvaluateWithError: *const fn (Cf, *?Cf) callconv(.c) u8,
    SecTrustCopyCertificateChain: *const fn (Cf) callconv(.c) ?Cf,

    const path = "/System/Library/Frameworks/Security.framework/Security";
};

var load_mutex: Lock = .{};
var load_state: enum { uninitialized, loaded } = .uninitialized;
var loaded_table: Security = undefined;
var loaded_library: ?std.DynLib = null;

pub fn load() Error!*const Security {
    @setRuntimeSafety(true);
    load_mutex.lock();
    defer load_mutex.unlock();
    if (load_state == .loaded) return &loaded_table;
    var library = std.DynLib.open(Security.path) catch return error.SystemTrustUnavailable;
    var table: Security = undefined;
    const fields = @typeInfo(Security).@"struct";
    inline for (fields.field_names, fields.field_types) |name, Symbol| {
        @field(table, name) = library.lookup(Symbol, name) orelse {
            library.close();
            return error.SystemTrustUnavailable;
        };
    }
    // The library stays open: every resolved symbol points into it for the
    // life of the process.
    loaded_library = library;
    loaded_table = table;
    load_state = .loaded;
    return &loaded_table;
}

/// A missing framework or a missing symbol fails closed without poisoning the
/// table; the next evaluation retries the load.
pub fn open(framework: []const u8, table: *Security) error{SystemTrustUnavailable}!void {
    @setRuntimeSafety(true);
    var library = std.DynLib.open(framework) catch return error.SystemTrustUnavailable;
    var resolved: Security = undefined;
    const fields = @typeInfo(Security).@"struct";
    inline for (fields.field_names, fields.field_types) |name, Symbol| {
        @field(resolved, name) = library.lookup(Symbol, name) orelse {
            library.close();
            return error.SystemTrustUnavailable;
        };
    }
    table.* = resolved;
}
