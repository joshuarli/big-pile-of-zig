//! The captured xz corpora: warp's header-and-records format, with the
//! binary payloads committed as base64 beside this file and decoded by the
//! build. An input is named by a generator spec and reproduced here, not
//! stored, so a record names only its producer, format, params, stream and
//! expected length.

const std = @import("std");

pub const gen = @import("testdata/gen.zig");
const fixtures = @import("fixtures");

pub const streams_corpus = fixtures.xz_streams_corpus;
pub const seven_zip_corpus = fixtures.xz_7zip_corpus;
pub const invalid_corpus = fixtures.xz_invalid_corpus;

pub const max_fields = 8;
/// The largest input a corpus record may name; the committed corpora stay
/// well under it, and a corrupt length cannot allocate beyond it.
pub const max_input_len = 64 << 20;

pub const Corpus = struct {
    sources: []const u8,
    fields: usize,
    body: []const u8,

    pub fn parse(bytes: []const u8) error{BadCorpus}!Corpus {
        const end = std.mem.find(u8, bytes, "\n\n") orelse return error.BadCorpus;
        var lines = std.mem.splitScalar(u8, bytes[0..end], '\n');
        _ = lines.next() orelse return error.BadCorpus;
        const sources = lines.next() orelse return error.BadCorpus;
        const fields_line = lines.next() orelse return error.BadCorpus;
        if (!std.mem.startsWith(u8, fields_line, "fields: ")) return error.BadCorpus;
        return .{
            .sources = sources,
            .fields = std.mem.count(u8, fields_line["fields: ".len..], " ") + 1,
            .body = bytes[end + 2 ..],
        };
    }

    pub fn records(c: Corpus) Iterator {
        return .{ .corpus = c };
    }
};

pub const Record = struct {
    fields: [max_fields][]const u8,
    index: usize,
};

pub const Iterator = struct {
    corpus: Corpus,
    at: usize = 0,
    index: usize = 0,

    pub fn next(it: *Iterator) ?Record {
        const body = it.corpus.body;
        if (it.at >= body.len) return null;
        var r: Record = .{ .fields = undefined, .index = it.index };
        for (0..it.corpus.fields) |f| {
            if (it.at + 4 > body.len) return null;
            const len = std.mem.readInt(u32, body[it.at..][0..4], .little);
            it.at += 4;
            if (len > body.len - it.at) return null;
            r.fields[f] = body[it.at..][0..len];
            it.at += len;
        }
        it.index += 1;
        return r;
    }
};

/// Regenerates the input a record names from one or more `kind seed
/// length` specs joined with ` + `, in that order.
pub fn input(gpa: std.mem.Allocator, spec: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var parts = std.mem.splitSequence(u8, spec, " + ");
    while (parts.next()) |part| {
        var it = std.mem.splitScalar(u8, part, ' ');
        const kind = std.meta.stringToEnum(gen.Kind, it.next() orelse return error.InvalidSpec) orelse return error.InvalidSpec;
        const seed = std.fmt.parseInt(u64, it.next() orelse return error.InvalidSpec, 10) catch return error.InvalidSpec;
        const len = std.fmt.parseInt(usize, it.next() orelse return error.InvalidSpec, 10) catch return error.InvalidSpec;
        if (it.next() != null) return error.InvalidSpec;
        const at = out.items.len;
        if (len > max_input_len - at) return error.InputTooLarge;
        try out.resize(gpa, at + len);
        gen.fill(kind, seed, out.items[at..]);
    }
    return out.toOwnedSlice(gpa);
}
