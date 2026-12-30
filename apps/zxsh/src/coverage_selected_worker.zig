//! Narrow same-program selected leaf admission for text coverage. No public worker CLI.
//! Real discovery, regular-file acquisition, source AST and verified Program
//! are reconstructed independently inside the existing authenticated worker.
const std = @import("std");
const builtin = @import("builtin");
const rootfs = @import("rootfs");
const zxsh = @import("zxsh.zig");
const discovery_mod = @import("xsht_discovery.zig");
const identity = @import("test_identity.zig");
const leaf = @import("coverage_leaf_admission.zig");
const denominator = @import("coverage_denominator.zig");
const Span = @import("source.zig").Span;
const Hash = std.crypto.hash.sha2.Sha256;
const Allocator = std.mem.Allocator;
pub const mode_marker = "selected-leaf-v1";
pub const max_id_bytes = 4096;
pub const max_manifest_bytes = 1024 * 1024;
pub const max_receipt_bytes = 16 * 1024 * 1024;
const max_files = 4096;

pub const Prepared = @FieldType(zxsh.Prepared, "program");

pub const Source = struct {
    snapshot: leaf.Snapshot,
    relative: []const u8,
    metadata: denominator.Metadata,
    ast: zxsh.ast.Program,
};
pub const Admission = struct {
    program: Prepared,
    sources: []const Source,
    id: []const u8,
    path: []const u8,
    definition: Span,
    assertion: Span,
    plan: leaf.Plan,
    program_digest: [32]u8,
    discovery_digest: [32]u8,
    metadata_digest: [32]u8,
    manifest: []const u8,
    legacy_refused: bool,
    fingerprint: [32]u8,
};

fn count(hash: *Hash, n: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, n, .little);
    hash.update(&bytes);
}
fn framed(hash: *Hash, bytes: []const u8) void {
    count(hash, bytes.len);
    hash.update(bytes);
}
fn hashMetadata(hash: *Hash, value: denominator.Metadata) void {
    hash.update(&value.source_hash);
    count(hash, value.lines.len);
    for (value.lines) |line| count(hash, line);
    count(hash, value.procedures.len);
    for (value.procedures) |proc| {
        framed(hash, proc.name);
        count(hash, proc.line);
    }
    count(hash, value.branches.len);
    for (value.branches) |branch| {
        count(hash, branch.key.start);
        count(hash, branch.key.end);
        count(hash, branch.key.line);
        framed(hash, @tagName(branch.key.kind));
        count(hash, branch.arms);
    }
}
fn metadataDigest(sources: []const Source) [32]u8 {
    var hash = Hash.init(.{});
    hash.update("zxsht.coverage.authored-denominator.v1\x00");
    count(&hash, sources.len);
    for (sources) |source| {
        framed(&hash, source.relative);
        hash.update(&.{@intFromBool(source.snapshot.reported)});
        hashMetadata(&hash, source.metadata);
    }
    return hash.finalResult();
}
fn sourceManifest(arena: Allocator, sources: []const Source) ![]const u8 {
    var output: std.Io.Writer.Allocating = .init(arena);
    defer output.deinit();
    try output.writer.writeInt(u32, @intCast(sources.len), .little);
    for (sources) |source| {
        if (source.snapshot.path.len > max_manifest_bytes or output.written().len > max_manifest_bytes - source.snapshot.path.len or
            max_manifest_bytes - output.written().len - source.snapshot.path.len < 45) return error.UnsupportedCoverage;
        try output.writer.writeInt(u32, @intCast(source.snapshot.path.len), .little);
        try output.writer.writeAll(source.snapshot.path);
        try output.writer.writeInt(u64, source.snapshot.bytes.len, .little);
        var digest: [32]u8 = undefined;
        Hash.hash(source.snapshot.bytes, &digest, .{});
        try output.writer.writeAll(&digest);
        try output.writer.writeByte(@intFromBool(source.snapshot.reported));
    }
    return output.toOwnedSlice();
}
fn pathLessThan(_: void, a: Source, b: Source) bool {
    return std.mem.lessThan(u8, a.snapshot.path, b.snapshot.path);
}

const Target = struct { name: []const u8, definition: Span, assertion: Span };
fn matchingTarget(arena: Allocator, nodes: zxsh.ast.Program, relative: []const u8, id: []const u8) !?Target {
    var found: ?Target = null;
    for (nodes.stmts) |stmt| {
        if (stmt.kind == .use) return error.UnsupportedCoverage; // no imported source closure in this proof
        if (stmt.kind != .func or stmt.kind.func.kind != .@"test") continue;
        const f = stmt.kind.func;
        const candidate = try identity.identifier(arena, relative, f.name);
        if (!std.mem.eql(u8, candidate, id)) continue;
        if (found != null or f.signal != null or f.cli or f.params.len != 0 or f.body.stmts.len != 1) return error.UnsupportedCoverage;
        const authored = f.body.stmts[0];
        if (authored.kind != .assert or authored.kind.assert.message != null) return error.UnsupportedCoverage;
        found = .{ .name = f.name, .definition = f.span, .assertion = authored.kind.assert.cond.span };
    }
    return found;
}

/// Read-only ownership is not a scratch capability. Admit ordinary owned
/// 0755 project directories and 0644 sources without modifying permissions.
fn ownerPermitted(fd: std.c.fd_t, kind: u32) bool {
    if (comptime builtin.os.tag != .linux) return false;
    const linux = std.os.linux;
    const mask: linux.STATX = .{ .TYPE = true, .MODE = true, .UID = true, .INO = true };
    var value: linux.Statx = undefined;
    if (std.posix.errno(std.c.statx(fd, "", 0x1000, mask, &value)) != .SUCCESS) return false;
    const mode: u32 = value.mode;
    return value.mask.TYPE and value.mask.MODE and value.mask.UID and value.mask.INO and value.ino != 0 and
        value.uid == std.c.geteuid() and mode & 0o170000 == kind and mode & 0o022 == 0;
}

/// Check only the actual discovered source's ancestor directories beneath
/// the already-held project root, not unrelated directories or system paths.
fn ownedSourceParents(root: rootfs.Root, root_path: []const u8, relative: []const u8, io: std.Io) bool {
    if (relative.len == 0 or std.fs.path.isAbsolute(relative)) return false;
    var parts = std.mem.splitScalar(u8, relative, '/');
    while (parts.next()) |part| if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
    var parent = std.fs.path.dirname(relative) orelse return true;
    while (parent.len != 0) {
        const fd = rootfs.confine.open(root.fd, parent, .dir, 0, true) catch return false;
        const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = false } };
        defer file.close(io);
        if (!ownerPermitted(fd, 0o040000)) return false;
        var canonical: [std.Io.Dir.max_path_bytes]u8 = undefined;
        const len = file.realPath(io, &canonical) catch return false;
        if (len <= root_path.len or !std.mem.startsWith(u8, canonical[0..len], root_path) or
            canonical[root_path.len] != '/' or !std.mem.eql(u8, canonical[root_path.len + 1 .. len], parent)) return false;
        parent = std.fs.path.dirname(parent) orelse break;
    }
    return true;
}

test "selected source parent directories must be owned and nonwritable by others" {
    const t = std.testing;
    if (comptime builtin.os.tag != .linux) return error.SkipZigTest;
    var memory: std.heap.ArenaAllocator = .init(t.allocator);
    defer memory.deinit();
    const a = memory.allocator();
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const root_path = try tmp.dir.realPathFileAlloc(t.io, ".", a);
    try tmp.dir.createDirPath(t.io, "tests/xsh");
    const parent = try tmp.dir.openDir(t.io, "tests", .{});
    defer parent.close(t.io);
    try parent.setPermissions(t.io, .fromMode(0o755));
    const child = try tmp.dir.openDir(t.io, "tests/xsh", .{});
    defer child.close(t.io);
    try child.setPermissions(t.io, .fromMode(0o755));
    const root = try rootfs.Root.openSearchable(root_path);
    defer root.close();
    try t.expect(ownedSourceParents(root, root_path, "tests/xsh/basic.xsh", t.io));
    try parent.setPermissions(t.io, .fromMode(0o777));
    try t.expect(!ownedSourceParents(root, root_path, "tests/xsh/basic.xsh", t.io));
    try parent.setPermissions(t.io, .fromMode(0o755));
    try tmp.dir.symLink(t.io, "tests", "alias", .{ .is_directory = true });
    try t.expect(!ownedSourceParents(root, root_path, "alias/xsh/basic.xsh", t.io));
    try t.expect(!ownedSourceParents(root, root_path, "missing/basic.xsh", t.io));
    try t.expect(!ownedSourceParents(root, root_path, "../outside.xsh", t.io));
}

fn sameSpan(a: Span, b: Span) bool {
    return a.start == b.start and a.end == b.end;
}

/// This bounded proof deliberately refuses configured roots/includes/excludes,
/// symlinked/hard-linked sources, foreign files, imports, and unresolved AST
/// metadata. Production config/discovery integration remains separate. The
/// ordinary Discovery walker (not a provided file list) finds both originals.
pub fn prepare(arena: Allocator, io: std.Io, env: *const std.process.Environ.Map, err: *std.Io.Writer, root: []const u8, id: []const u8) !Admission {
    if (comptime builtin.os.tag != .linux) return error.UnsupportedCoverage;
    if (id.len == 0 or id.len > max_id_bytes or !std.unicode.utf8ValidateSlice(id) or std.mem.indexOfScalar(u8, id, 0) != null or
        root.len < 2 or root[root.len - 1] == '/' or !std.fs.path.isAbsolutePosix(root) or env.get("XSH_MODULE_PATH") != null) return error.UnsupportedCoverage;
    const boundary = try rootfs.Root.openSearchable(root);
    defer boundary.close();
    const root_file: std.Io.File = .{ .handle = boundary.fd, .flags = .{ .nonblocking = false } };
    var root_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const root_len = try root_file.realPath(io, &root_buffer);
    if (!std.mem.eql(u8, root, root_buffer[0..root_len]) or !ownerPermitted(boundary.fd, 0o040000)) return error.UnsupportedCoverage;
    // No config is needed for the original isolated fixture. Reject a new
    // root configuration before discovering (relative includes otherwise use cwd).
    // Discovery and the actual loader look for ancestor configurations.
    // Do not let this isolated proof read any outside the private root.
    var ancestor = root;
    while (true) {
        const config = try std.fs.path.join(arena, &.{ ancestor, "xsht-config.ini" });
        if (std.Io.Dir.cwd().statFile(io, config, .{ .follow_symlinks = false })) |_| return error.UnsupportedCoverage else |failure| switch (failure) {
            error.FileNotFound => {},
            else => return error.UnsupportedCoverage,
        }
        const parent = std.fs.path.dirname(ancestor) orelse break;
        if (std.mem.eql(u8, ancestor, parent)) break;
        ancestor = parent;
    }
    var discovery: discovery_mod.Discovery = .{ .arena = arena, .io = io, .err = err, .cwd = root, .unconfigured_only = true };
    const paths = try discovery.coverageScripts(null);
    const exclusions = try discovery.coverageExcludes();
    if (exclusions.len != 0 or paths.len == 0 or paths.len > max_files) return error.UnsupportedCoverage;
    var configs = discovery.configs.valueIterator();
    while (configs.next()) |doc| if (doc.* != null) return error.UnsupportedCoverage;
    var sources: std.ArrayList(Source) = .empty;
    var remaining: usize = zxsh.max_source_bytes;
    var remaining_sites: usize = zxsh.coverage_sites.max_sites;
    for (paths) |path| {
        const absolute = try std.fs.path.resolve(arena, &.{ root, path });
        if (!std.mem.startsWith(u8, absolute, root) or absolute.len <= root.len or absolute[root.len] != '/' or !std.unicode.utf8ValidateSlice(absolute)) return error.UnsupportedCoverage;
        const relative = absolute[root.len + 1 ..];
        if (relative.len == 0 or std.mem.eql(u8, relative, "xsht-config.ini") or !ownedSourceParents(boundary, root, relative, io))
            return error.UnsupportedCoverage;
        // Acquire beneath the independently held private-root descriptor.
        // The regular-file helper pins before reopening nonblocking for I/O.
        const fd = try rootfs.confine.openRegular(boundary.fd, relative);
        const file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
        defer file.close(io);
        var canonical: [std.Io.Dir.max_path_bytes]u8 = undefined;
        const len = try file.realPath(io, &canonical);
        if (!std.mem.eql(u8, absolute, canonical[0..len])) return error.UnsupportedCoverage;
        const before = try file.stat(io);
        if (before.kind != .file or before.nlink != 1 or !ownerPermitted(fd, 0o100000) or absolute.len > remaining) return error.UnsupportedCoverage;
        remaining -= absolute.len;
        if (before.size > remaining) return error.UnsupportedCoverage;
        var buffer: [8192]u8 = undefined;
        var reader = file.reader(io, &buffer);
        const bytes = try reader.interface.allocRemaining(arena, .limited(remaining));
        const after = try file.stat(io);
        if (before.inode != after.inode or before.nlink != after.nlink or before.size != after.size or before.size != bytes.len or
            !std.meta.eql(before.mtime, after.mtime) or !std.meta.eql(before.ctime, after.ctime) or !std.unicode.utf8ValidateSlice(bytes)) return error.UnsupportedCoverage;
        const final_len = try file.realPath(io, &canonical);
        if (!std.mem.eql(u8, absolute, canonical[0..final_len]) or !ownerPermitted(fd, 0o100000)) return error.UnsupportedCoverage;
        remaining -= bytes.len;
        const source = try zxsh.Source.init(arena, absolute, bytes);
        var diagnostics: zxsh.diag.List = .{ .arena = arena };
        const nodes = try zxsh.parser.parse(arena, source, &diagnostics);
        if (diagnostics.items.items.len != 0) return error.UnsupportedCoverage;
        const metadata = try denominator.extract(arena, absolute, bytes, 0, nodes);
        for ([_]usize{ metadata.lines.len, metadata.procedures.len, metadata.branches.len }) |n| {
            if (n > remaining_sites) return error.UnsupportedCoverage;
            remaining_sites -= n;
        }
        for (metadata.branches) |branch| {
            if (branch.arms > remaining_sites) return error.UnsupportedCoverage;
            remaining_sites -= branch.arms;
        }
        try sources.append(arena, .{ .snapshot = .{ .path = absolute, .bytes = bytes, .reported = true }, .relative = relative, .metadata = metadata, .ast = nodes });
    }
    std.mem.sort(Source, sources.items, {}, pathLessThan);
    const snapshots = try arena.alloc(leaf.Snapshot, sources.items.len);
    var selected: ?usize = null;
    var selected_target: ?Target = null;
    for (sources.items, snapshots, 0..) |source, *snapshot, index| {
        snapshot.* = source.snapshot;
        if (try matchingTarget(arena, source.ast, source.relative, id)) |found| {
            if (selected != null) return error.UnsupportedCoverage;
            selected = index;
            selected_target = found;
        }
    }
    // Binds every actual canonical source, including all unselected sources.
    const discovered = try leaf.snapshotDigest(arena, snapshots);
    const meta = metadataDigest(sources.items);
    const manifest = try sourceManifest(arena, sources.items);
    const source = sources.items[selected orelse return error.UnsupportedCoverage];
    const target = selected_target orelse return error.UnsupportedCoverage;
    var sidecar: leaf.Sidecar = .{};
    var coverage: zxsh.CoveragePreparation = .{ .recorder = .{ .selected = &sidecar } };
    const lowered = try zxsh.prepareTestCoverage(arena, io, env, source.snapshot.path, source.snapshot.bytes, &coverage);
    const program = switch (lowered) {
        .prepared => |proof| switch (proof) {
            .program => |p| p,
            .rejected => return error.UnsupportedCoverage,
        },
        .project_error => return error.UnsupportedCoverage,
    };
    const loaded = coverage.loaded orelse return error.UnsupportedCoverage;
    if (loaded.files.len != 1 or loaded.parsed.len != 1 or loaded.files[0].imports.len != 0 or
        loaded.files[0].invalid_utf8_offset != null or loaded.files[0].embedded != null or loaded.parsed[0].diagnostics.len != 0 or
        loaded.source.files.len != 1 or loaded.source.files[0].start != 0 or
        loaded.config_files.len != 0 or loaded.import_paths.len != 0 or
        !std.mem.eql(u8, loaded.files[0].absolute, source.snapshot.path) or !std.mem.eql(u8, loaded.files[0].text, source.snapshot.bytes) or
        program.source.text.ptr != loaded.source.text.ptr or program.source.text.len != loaded.source.text.len or
        program.source.files.ptr != loaded.source.files.ptr or program.source.files.len != loaded.source.files.len) return error.UnsupportedCoverage;
    // Derive the actual selected AST spans from the loader-owned parse, not
    // externally supplied indices or an earlier independent AST.
    const loaded_ast = loaded.parsed[0].program orelse return error.UnsupportedCoverage;
    const current = (try matchingTarget(arena, loaded_ast, source.relative, id)) orelse return error.UnsupportedCoverage;
    if (!std.mem.eql(u8, target.name, current.name) or !sameSpan(target.definition, current.definition) or !sameSpan(target.assertion, current.assertion)) return error.UnsupportedCoverage;
    const loaded_metadata = try denominator.extract(arena, source.snapshot.path, loaded.files[0].text, 0, loaded_ast);
    var expected_meta = Hash.init(.{});
    var actual_meta = Hash.init(.{});
    hashMetadata(&expected_meta, source.metadata);
    hashMetadata(&actual_meta, loaded_metadata);
    if (!std.mem.eql(u8, &expected_meta.finalResult(), &actual_meta.finalResult())) return error.UnsupportedCoverage;
    switch (try zxsh.verify.verify(arena, program.ir)) {
        .ok => {},
        .failed => return error.UnsupportedCoverage,
    }
    var function: ?u32 = null;
    for (program.ir.functions, 0..) |f, index| {
        if (!std.mem.eql(u8, f.name, current.name)) continue;
        if (function != null) return error.UnsupportedCoverage;
        function = std.math.cast(u32, index) orelse return error.UnsupportedCoverage;
    }
    const plan = try leaf.Plan.admitVerified(program.ir, sidecar, function orelse return error.UnsupportedCoverage, current.name,
        std.math.cast(u32, program.source.text.len) orelse return error.UnsupportedCoverage, current.definition, current.assertion);
    try receiptBudget(plan);
    const program_digest = try zxsh.prepared_cache.coverageProgramDigest(arena, program.ir);
    var binding = Hash.init(.{});
    binding.update("zxsht.coverage.selected-worker.v1\x00");
    binding.update(&plan.fingerprint(id, program_digest, discovered, current.definition, current.assertion));
    binding.update(&meta);
    framed(&binding, manifest);
    binding.update(&.{@intFromBool(coverage.recorder.unsupported)});
    return .{
        .program = program, .sources = sources.items, .id = id, .path = source.snapshot.path,
        .definition = current.definition, .assertion = current.assertion, .plan = plan,
        .program_digest = program_digest, .discovery_digest = discovered, .metadata_digest = meta, .manifest = manifest, .legacy_refused = coverage.recorder.unsupported, .fingerprint = binding.finalResult(),
    };
}

pub fn receiptBudget(plan: leaf.Plan) !void {
    if (plan.code_len == 0 or plan.code_len > zxsh.coverage_sites.max_sites or
        plan.bytes() > max_receipt_bytes or @as(usize, plan.code_len) > (max_receipt_bytes - plan.bytes()) / @sizeOf(u64)) return error.UnsupportedCoverage;
}

// A one-shot request/response domain, never accepted from an ordinary worker
// public argv or child coverage wire. The nonce is locally generated by the parent.
pub const request_magic = "ZSLCREQ1";
pub const receipt_magic = "ZSLCREC1";
fn rangeIdentity(admission: Admission) [10]u32 {
    return .{ admission.plan.code_len, admission.plan.selected, admission.plan.entry.start, admission.plan.entry.len,
        admission.plan.test_body.start, admission.plan.test_body.len, admission.definition.start, admission.definition.end,
        admission.assertion.start, admission.assertion.end };
}

pub const Request = struct {
    nonce: [32]u8,
    fingerprint: [32]u8,
    program_digest: [32]u8,
    discovery_digest: [32]u8,
    metadata_digest: [32]u8,
    ranges: [10]u32,
    id: []const u8,
    manifest: []const u8,

    pub fn from(admission: Admission, nonce: [32]u8) Request {
        return .{
            .nonce = nonce, .fingerprint = admission.fingerprint, .program_digest = admission.program_digest,
            .discovery_digest = admission.discovery_digest, .metadata_digest = admission.metadata_digest,
            .ranges = rangeIdentity(admission), .id = admission.id, .manifest = admission.manifest,
        };
    }
    pub fn matches(self: Request, admission: Admission) !void {
        if (!std.mem.eql(u8, &self.fingerprint, &admission.fingerprint) or !std.mem.eql(u8, self.id, admission.id) or
            !std.mem.eql(u8, &self.program_digest, &admission.program_digest) or !std.mem.eql(u8, &self.discovery_digest, &admission.discovery_digest) or
            !std.mem.eql(u8, &self.metadata_digest, &admission.metadata_digest) or
            !std.mem.eql(u32, &self.ranges, &rangeIdentity(admission)) or !std.mem.eql(u8, self.manifest, admission.manifest)) return error.UnsupportedCoverage;
    }
};
pub const ReceiptHeader = struct {
    nonce: [32]u8,
    fingerprint: [32]u8,
    selected: u32,
    bits: u32,
    counters: u32,
    invalid: bool,
};
pub const Receipt = struct {
    header: ReceiptHeader,
    bits: []const u8,
    counters: []const u64,
};

pub const request_header_bytes = request_magic.len + 5 * 32 + 10 * 4 + 2 * 4;
pub const receipt_header_bytes = receipt_magic.len + 32 + 32 + 4 + 4 + 4 + 1;

pub fn encodeRequest(request: Request) ![request_header_bytes]u8 {
    if (request.id.len == 0 or request.id.len > max_id_bytes or request.manifest.len == 0 or request.manifest.len > max_manifest_bytes) return error.UnsupportedCoverage;
    var bytes: [request_header_bytes]u8 = undefined;
    @memcpy(bytes[0..8], request_magic);
    @memcpy(bytes[8..40], &request.nonce);
    @memcpy(bytes[40..72], &request.fingerprint);
    @memcpy(bytes[72..104], &request.program_digest);
    @memcpy(bytes[104..136], &request.discovery_digest);
    @memcpy(bytes[136..168], &request.metadata_digest);
    for (request.ranges, 0..) |n, i| std.mem.writeInt(u32, bytes[168 + i * 4 ..][0..4], n, .little);
    std.mem.writeInt(u32, bytes[208..212], @intCast(request.id.len), .little);
    std.mem.writeInt(u32, bytes[212..216], @intCast(request.manifest.len), .little);
    return bytes;
}
pub const RequestSizes = struct { id: usize, manifest: usize };
pub fn requestSizes(bytes: *const [request_header_bytes]u8) !RequestSizes {
    if (!std.mem.eql(u8, bytes[0..8], request_magic)) return error.UnsupportedCoverage;
    const id_len = std.mem.readInt(u32, bytes[208..212], .little);
    const manifest_len = std.mem.readInt(u32, bytes[212..216], .little);
    if (id_len == 0 or id_len > max_id_bytes or manifest_len == 0 or manifest_len > max_manifest_bytes) return error.UnsupportedCoverage;
    return .{ .id = id_len, .manifest = manifest_len };
}
pub fn decodeRequest(bytes: *const [request_header_bytes]u8, id: []const u8, manifest: []const u8) !Request {
    const sizes = try requestSizes(bytes);
    if (sizes.id != id.len or sizes.manifest != manifest.len or !std.unicode.utf8ValidateSlice(id) or std.mem.indexOfScalar(u8, id, 0) != null) return error.UnsupportedCoverage;
    var ranges: [10]u32 = undefined;
    for (&ranges, 0..) |*n, i| n.* = std.mem.readInt(u32, bytes[168 + i * 4 ..][0..4], .little);
    return .{ .nonce = bytes[8..40].*, .fingerprint = bytes[40..72].*, .program_digest = bytes[72..104].*,
        .discovery_digest = bytes[104..136].*, .metadata_digest = bytes[136..168].*, .ranges = ranges, .id = id, .manifest = manifest };
}
pub fn encodeReceipt(header: ReceiptHeader) [receipt_header_bytes]u8 {
    var bytes: [receipt_header_bytes]u8 = undefined;
    @memcpy(bytes[0..8], receipt_magic);
    @memcpy(bytes[8..40], &header.nonce);
    @memcpy(bytes[40..72], &header.fingerprint);
    std.mem.writeInt(u32, bytes[72..76], header.selected, .little);
    std.mem.writeInt(u32, bytes[76..80], header.bits, .little);
    std.mem.writeInt(u32, bytes[80..84], header.counters, .little);
    bytes[84] = @intFromBool(header.invalid);
    return bytes;
}
pub fn decodeReceipt(bytes: *const [receipt_header_bytes]u8) !ReceiptHeader {
    if (!std.mem.eql(u8, bytes[0..8], receipt_magic) or bytes[84] > 1) return error.UnsupportedCoverage;
    return .{ .nonce = bytes[8..40].*, .fingerprint = bytes[40..72].*, .selected = std.mem.readInt(u32, bytes[72..76], .little),
        .bits = std.mem.readInt(u32, bytes[76..80], .little), .counters = std.mem.readInt(u32, bytes[80..84], .little), .invalid = bytes[84] == 1 };
}
pub const Session = struct {
    request: Request,
    plan: leaf.Plan,
    consumed: bool = false,

    pub fn checkHeader(self: *const Session, header: ReceiptHeader) !void {
        try receiptBudget(self.plan);
        if (self.consumed or header.invalid or !std.mem.eql(u8, &header.nonce, &self.request.nonce) or
            !std.mem.eql(u8, &header.fingerprint, &self.request.fingerprint) or header.selected != self.plan.selected or
            header.bits != self.plan.bytes() or header.counters != self.plan.code_len) return error.UnsupportedCoverage;
    }
    pub fn finish(self: *Session, header: ReceiptHeader, bits: []const u8, counters: []const u64, passed: bool, child: []const u8, cleanup: []const u8) !void {
        const admitted = self.checkHeader(header);
        self.consumed = true; // every attempted complete frame is terminal
        try admitted;
        if (cleanup.len != 0) return error.UnsupportedCoverage;
        try self.plan.validate(bits, counters, header.invalid, passed, child);
    }
};

pub const Execution = struct {
    request: Request,
    plan: leaf.Plan,
    dispatch: leaf.Dispatch,

    pub fn header(self: Execution) ReceiptHeader {
        return .{ .nonce = self.request.nonce, .fingerprint = self.request.fingerprint, .selected = self.plan.selected,
            .bits = @intCast(self.dispatch.bits.len), .counters = @intCast(self.dispatch.counters.len), .invalid = self.dispatch.invalid.load(.monotonic) };
    }
};


// Native qualification evidence only. This is not an admission input or a
// shipping output format. An explicit flag requests one exclusive regular file
// in an already-created 0700 proof directory within the current admitted root;
// no request-supplied pathname, arbitrary target, overwrite or scratch authority.
pub const proof_receipt_env = "ZXSH_SELECTED_WORKER_PROOF";
pub const proof_receipt_dir = ".selected-worker-proof";
pub fn writeEvidence(gpa: Allocator, io: std.Io, root: []const u8, parent: Admission, assigned: Request, receipt: Receipt) !void {
    if (comptime !@import("zxsh_options").native_tests or builtin.os.tag != .linux) return error.UnsupportedCoverage;
    const project = try rootfs.Root.openSearchable(root);
    defer project.close();
    const project_file: std.Io.File = .{ .handle = project.fd, .flags = .{ .nonblocking = false } };
    var canonical: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try project_file.realPath(io, &canonical);
    if (!std.mem.eql(u8, root, canonical[0..len]) or !ownerPermitted(project.fd, 0o040000)) return error.UntrustedScratch;
    const fd = try rootfs.confine.open(project.fd, proof_receipt_dir, .dir, 0, true);
    const directory: std.Io.Dir = .{ .handle = fd };
    defer directory.close(io);
    const proof_file: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = false } };
    const proof_len = try proof_file.realPath(io, &canonical);
    const expected = try std.fs.path.join(gpa, &.{ root, proof_receipt_dir });
    defer gpa.free(expected);
    if (!std.mem.eql(u8, expected, canonical[0..proof_len]) or !ownerPermitted(fd, 0o040000) or
        (try proof_file.stat(io)).permissions.toMode() & 0o777 != 0o700) return error.UntrustedScratch;
    var discard: std.Io.Writer.Discarding = .init(&.{});
    try evidencePayload(&discard.writer, parent, assigned, receipt);
    const size = discard.fullCount();
    if (size == 0 or size > max_receipt_bytes) return error.UnsupportedCoverage;
    const bytes = try gpa.alloc(u8, @intCast(size));
    defer gpa.free(bytes);
    var writer = std.Io.Writer.fixed(bytes);
    try evidencePayload(&writer, parent, assigned, receipt);
    if (writer.buffered().len != bytes.len) return error.UnsupportedCoverage;
    const file = try directory.createFile(io, "selected-worker-raw.receipt", .{ .exclusive = true, .permissions = .fromMode(0o600) });
    defer file.close(io);
    const info = try file.stat(io);
    if (info.kind != .file or info.nlink != 1 or info.permissions.toMode() & 0o777 != 0o600) return error.UntrustedScratch;
    try file.writeStreamingAll(io, bytes);
}
fn rawBytes(writer: *std.Io.Writer, bytes: []const u8) !void {
    try writer.writeInt(u32, std.math.cast(u32, bytes.len) orelse return error.UnsupportedCoverage, .little);
    try writer.writeAll(bytes);
}
fn evidencePayload(writer: *std.Io.Writer, parent: Admission, assigned: Request, receipt: Receipt) !void {
    try writer.writeAll("ZXRW0001");
    try writer.writeAll(&assigned.nonce);
    try writer.writeAll(&assigned.fingerprint);
    try writer.writeAll(&assigned.program_digest);
    try writer.writeAll(&assigned.discovery_digest);
    try writer.writeAll(&assigned.metadata_digest);
    for ([_]u32{ parent.plan.code_len, parent.plan.selected, parent.plan.entry.start, parent.plan.entry.len,
        parent.plan.test_body.start, parent.plan.test_body.len, parent.plan.procedure_pc, parent.plan.statement_pc,
        parent.plan.assertion_failure_pc, parent.plan.return_pc, parent.definition.start, parent.definition.end,
        parent.assertion.start, parent.assertion.end }) |n| try writer.writeInt(u32, n, .little);
    try writer.writeByte(@intFromBool(parent.legacy_refused));
    try rawBytes(writer, assigned.id);
    try rawBytes(writer, assigned.manifest);
    try writer.writeAll(&encodeReceipt(receipt.header));
    try writer.writeAll(receipt.bits);
    for (receipt.counters) |n| try writer.writeInt(u64, n, .little);
    try writer.writeInt(u32, @intCast(parent.sources.len), .little);
    for (parent.sources) |source| {
        try rawBytes(writer, source.relative);
        try rawBytes(writer, source.snapshot.path);
        try writer.writeByte(@intFromBool(source.snapshot.reported));
        try writer.writeAll(&source.metadata.source_hash);
        try writer.writeInt(u32, @intCast(source.metadata.lines.len), .little);
        for (source.metadata.lines) |line| try writer.writeInt(u32, line, .little);
        try writer.writeInt(u32, @intCast(source.metadata.procedures.len), .little);
        for (source.metadata.procedures) |proc| {
            try rawBytes(writer, proc.name);
            try writer.writeInt(u32, proc.line, .little);
        }
        try writer.writeInt(u32, @intCast(source.metadata.branches.len), .little);
        for (source.metadata.branches) |branch| {
            try writer.writeInt(u32, branch.key.start, .little);
            try writer.writeInt(u32, branch.key.end, .little);
            try writer.writeInt(u32, branch.key.line, .little);
            try rawBytes(writer, @tagName(branch.key.kind));
            try writer.writeInt(u32, branch.arms, .little);
        }
    }
}
