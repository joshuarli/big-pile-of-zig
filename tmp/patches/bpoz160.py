import sys
p=sys.argv[1]
s=open(p).read()
a="""            const typed = try self.parseEmbedded(start, @intCast(t.len), true);
            pos.* = typed.span.end;"""
b="""            const typed = try self.parseEmbedded(start, @intCast(t.len), true);
            try self.rejectCommandCall(typed);
            pos.* = typed.span.end;"""
assert a in s; s=s.replace(a,b,1)
a="""    fn parseWord(self: *Parser, pos: *u32) Error!ast.Word {"""
b="""    fn rejectCommandCall(self: *Parser, typed: *const ast.Expr) Error!void {
        var e = typed;
        while (e.kind == .method and !e.kind.method.conversion) {
            const m = e.kind.method;
            if (m.receiver.kind == .paren and m.receiver.span.start == typed.span.start) {
                const message = try self.diags.fmt("command args cannot contain call expressions; try `$.{s}()` or bind to a let first", .{m.name});
                const help = try self.diags.fmt("use `$` shorthand -> $.{s}{s}", .{ m.name, self.source.text[m.name_span.end..e.span.end] });
                try self.diags.add(.{ .code = "parse.command-call-expr", .message = message, .span = .{ .start = m.receiver.span.end, .end = m.name_span.end }, .label = message, .help = help });
                return error.Reported;
            }
            e = m.receiver;
        }
    }

    fn parseWord(self: *Parser, pos: *u32) Error!ast.Word {"""
assert a in s; s=s.replace(a,b,1)
open(p,'w').write(s)
