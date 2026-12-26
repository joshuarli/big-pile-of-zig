//! Markup tokenized and parsed whole and in pieces, on Zig's coverage-guided
//! fuzzer. `zig build fuzz` runs each target once over its seeds. The
//! html5lib and WPT suites hold what the tree has to be.

const std = @import("std");
const html = @import("html");
const Document = html.Document;
const Smith = std.testing.Smith;
const gpa = std.testing.allocator;

const words = [_][]const u8{
    "<",          ">",      "</",        "<table>", "<tr>",      "<td>",      "</table>",      "<b>",
    "</b>",       "<i>",    "</i>",      "<a>",     "</a>",      "<p>",       "</p>",          "<svg>",
    "</svg>",     "<math>", "<mi>",      "<desc>",  "<select>",  "<option>",  "<template>",    "</template>",
    "<!--",       "-->",    "--!>",      "&",       "amp;",      "&#x",       "&not",          "0",
    " ",          "=",      "'",         "\"",      "<form>",    "</form>",   "<noscript>",    "<title>",
    "</title>",   "<li>",   "<script>",  "</",      "script>",   "<style>",   "<textarea>\n",  "\x00",
    "\r",         "\n",     "text",      "<![CDATA[", "]]>",     "<frameset>", "<body a=1>",   "<html b=2>",
    "<button>",   "<nobr>", "<font color=x>", "<?pi", "/>",      "<caption>", "<foreignObject>", "<!DOCTYPE html>",
    "<!doctype",  "<!",     "<br/>",     "\u{e9}",  "\u{10ffff}", "\xff",     "<col>",         "<annotation-xml encoding=text/html>",
};

const Markup = struct {
    buffer: [600]u8 = undefined,
    len: usize = 0,

    fn fill(self: *Markup, smith: *Smith) []const u8 {
        for (0..smith.valueRangeAtMost(u8, 0, 14)) |_| {
            var own: [4]u8 = undefined;
            const word = if (smith.valueRangeAtMost(u8, 0, 9) == 0) own[0..smith.slice(&own)] else words[smith.index(words.len)];
            @memcpy(self.buffer[self.len..][0..word.len], word);
            self.len += word.len;
        }
        return self.buffer[0..self.len];
    }
};

/// Feeds the text, whole or in pieces that `smith` cuts.
fn feed(reader: anytype, text: []const u8, smith: ?*Smith) !void {
    var rest = text;
    while (rest.len > 0) {
        const size = if (smith) |random| random.valueRangeAtMost(u16, 1, @intCast(rest.len)) else rest.len;
        try reader.feed(rest[0..size]);
        rest = rest[size..];
    }
}

fn inOrder(_: void, a: html.ParseError, b: html.ParseError) bool {
    if (a.line != b.line) return a.line < b.line;
    if (a.column != b.column) return a.column < b.column;
    return @intFromEnum(a.code) < @intFromEnum(b.code);
}

fn tokens(text: []const u8, state: html.Tokenizer.TextState, smith: ?*Smith) ![]u8 {
    var tokenizer: html.Tokenizer = .init(gpa, .{ .errors = .collect });
    defer tokenizer.deinit();
    try tokenizer.setLastStartTag("title");
    tokenizer.setState(state);
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    var run = false;
    var rest = text;
    var ended = false;
    while (true) {
        while (try tokenizer.next()) |token| {
            if (run and token != .text) try out.writer.writeAll("\n");
            run = token == .text;
            switch (token) {
                // The runs of a text follow the pieces.
                .text => |chars| try out.writer.print("{x}", .{chars}),
                .start_tag, .end_tag => |tag| {
                    try out.writer.print("{t} {x} {}", .{ token, tag.name, tag.self_closing });
                    for (tag.attributes) |attribute| try out.writer.print(" {x}={x}", .{ attribute.name, attribute.value });
                    try out.writer.writeAll("\n");
                },
                .comment => |comment| try out.writer.print("comment {x}\n", .{comment}),
                .doctype => |doctype| try out.writer.print("doctype {?x} {?x} {?x} {}\n", .{ doctype.name, doctype.public_id, doctype.system_id, doctype.force_quirks }),
                .processing_instruction => |pi| try out.writer.print("pi {x} {x}\n", .{ pi.target, pi.data }),
                .eof => {
                    // The errors of one place come in any order.
                    std.mem.sort(html.ParseError, tokenizer.errors.items, {}, inOrder);
                    for (tokenizer.errors.items) |found| try out.writer.print("{t} {d}:{d}\n", .{ found.code, found.line, found.column });
                    return out.toOwnedSlice();
                },
            }
        }
        if (ended) return error.NoEnd;
        if (rest.len == 0) {
            tokenizer.finish();
            ended = true;
            continue;
        }
        const size = if (smith) |random| random.valueRangeAtMost(u16, 1, @intCast(rest.len)) else rest.len;
        try tokenizer.feed(rest[0..size]);
        rest = rest[size..];
    }
}

fn tokenized(_: void, smith: *Smith) !void {
    var markup: Markup = .{};
    const text = markup.fill(smith);
    const state = smith.value(html.Tokenizer.TextState);
    const whole = try tokens(text, state, null);
    defer gpa.free(whole);
    const pieces = try tokens(text, state, smith);
    defer gpa.free(pieces);
    try std.testing.expectEqualStrings(whole, pieces);
}

/// Writes a line for each node under `root`, and checks that the links
/// between the nodes agree.
fn dump(doc: *const Document, root: Document.Node.Index, out: *std.Io.Writer, seen: *usize) !void {
    var at = root;
    var depth: usize = 0;
    while (true) {
        seen.* += 1;
        if (seen.* > doc.nodes.items.len) return error.Cycle;
        const node = doc.node(at);
        try out.print("{d} {t} ", .{ depth, node.data });
        switch (node.data) {
            .document, .fragment => {},
            .doctype => |doctype| try out.print("{x} {x} {x}", .{ doctype.name, doctype.public_id, doctype.system_id }),
            .element => |element| {
                try out.print("{t} {s}", .{ element.namespace, element.name });
                for (element.attributes) |attribute| try out.print(" {t}:{x}={x}", .{ attribute.namespace, attribute.name, attribute.value });
                if (element.template_contents != .none) {
                    try out.writeAll(" {\n");
                    try dump(doc, element.template_contents, out, seen);
                    try out.writeAll("}");
                }
            },
            .text => |text| {
                try std.testing.expect(text.items.len > 0);
                try out.print("{x}", .{text.items});
            },
            .comment => |comment| try out.print("{x}", .{comment}),
            .processing_instruction => |pi| try out.print("{x} {x}", .{ pi.target, pi.data }),
        }
        try out.writeAll("\n");
        var previous: Document.Node.Index = .none;
        var children = doc.children(at);
        while (children.next()) |child| {
            try std.testing.expectEqual(at, doc.node(child).parent);
            try std.testing.expectEqual(previous, doc.node(child).prev_sibling);
            previous = child;
        }
        try std.testing.expectEqual(previous, node.last_child);
        if (node.first_child != .none) {
            at = node.first_child;
            depth += 1;
            continue;
        }
        while (doc.node(at).next_sibling == .none) {
            if (at == root) return;
            at = doc.node(at).parent;
            depth -= 1;
        }
        if (at == root) return;
        at = doc.node(at).next_sibling;
    }
}

const contexts = [_][]const u8{ "", "div", "template", "table", "tr", "td", "select", "title", "script", "colgroup", "caption", "html", "svg" };

fn tree(text: []const u8, context: []const u8, options: html.Parser.Options, smith: ?*Smith) ![]u8 {
    var parser: html.Parser = if (context.len == 0)
        try .init(gpa, options)
    else
        try .initFragment(gpa, .init(if (std.mem.eql(u8, context, "svg")) .svg else .html, context), options);
    defer parser.deinit();
    try feed(&parser, text, smith);
    var doc = try parser.finish();
    defer doc.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    try out.writer.print("{t}\n", .{doc.mode});
    var seen: usize = 0;
    try dump(&doc, .root, &out.writer, &seen);
    return out.toOwnedSlice();
}

fn parsed(_: void, smith: *Smith) !void {
    var markup: Markup = .{};
    const text = markup.fill(smith);
    const context = contexts[smith.index(contexts.len)];
    const options: html.Parser.Options = .{ .scripting = smith.value(html.Parser.Scripting) };
    errdefer std.debug.print("in {s}: \"{f}\"\n", .{ context, std.zig.fmtString(text) });
    const whole = try tree(text, context, options, null);
    defer gpa.free(whole);
    const pieces = try tree(text, context, options, smith);
    defer gpa.free(pieces);
    try std.testing.expectEqualStrings(whole, pieces);
}

test "tokens and their errors are the same in pieces" {
    try std.testing.fuzz({}, tokenized, .{});
}

test "a tree is sound and the same in pieces" {
    try std.testing.fuzz({}, parsed, .{});
}
