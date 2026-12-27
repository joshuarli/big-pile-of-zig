//! HTML in Zig, the way the WHATWG HTML standard parses it.
//!
//! `parse` turns UTF-8 bytes into a `Document`, and `parseFragment` parses
//! markup in the context of an element, as `innerHTML` does. `Parser` does
//! the same in chunks, so a document can stream through it. `Tokenizer` is
//! the stage before tree construction, for callers who only want tokens.
//! None of them do I/O.

const std = @import("std");
const testing = std.testing;

/// The HTML parser: tree construction, §13.2.6 of the standard.
pub const Parser = @import("Parser.zig");
pub const parse = Parser.parse;
pub const parseFragment = Parser.parseFragment;

/// A parsed document or fragment.
pub const Document = @import("Document.zig");
pub const Node = Document.Node;

/// The HTML tokenizer, §13.2.5 of the standard.
pub const Tokenizer = @import("Tokenizer.zig");
pub const Token = Tokenizer.Token;
pub const ParseError = Tokenizer.ParseError;
pub const ErrorCode = Tokenizer.ErrorCode;

test {
    testing.refAllDecls(@This());
}

test "a failed parse frees the tree and the parser" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator) !void {
            // Text in a table, misnested formatting, a template and a stray
            // `<html>` each grow lists of their own.
            const markup = "<!DOCTYPE html PUBLIC 'a' 'b'><html a=1><title>&amp;x</title><p id=a class='b c'>1<b>2<i>3</b>4</i>" ++
                "<table>stray<tr><td>x<caption><template><td>t</template></table><custom-tag d=&lt;><!--c--><?pi d?><svg xlink:href=1><html e=2>";
            var document = try parse(gpa, markup, .{});
            document.deinit();
            var fragment = try parseFragment(gpa, "<tr><td>a<b>b", .{ .namespace = .html, .name = "table", .attributes = &.{} }, .{});
            fragment.deinit();
            var tokenizer: Tokenizer = .init(gpa, .{ .errors = .collect });
            defer tokenizer.deinit();
            try tokenizer.feed("<a b=1 b=2></c d>&nosuch;<!--");
            tokenizer.finish();
            while ((try tokenizer.next()).? != .eof) {}
        }
    }.run, .{});
}
