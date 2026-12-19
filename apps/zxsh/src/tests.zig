const std = @import("std");
const zxsh = @import("zxsh.zig");
const types = @import("types.zig");
const ir = zxsh.ir;
const verify = zxsh.verify;
const process = @import("process");
const cli = @import("cli.zig");
const test_heap = @import("test_heap.zig");
const grep = @import("xsht_grep.zig");

const testing = std.testing;

test "unchecked dynamic operands require validation before interpretation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{
        "if row.ok { print yes }",
        "while row.ok { break }",
        "assert row.ok",
        "let xs = [n for n in [1] if row.ok]",
        "let found = 1 in row.xs",
        "let sorted = [row] |> sort-by .n",
        "let counted = [row] |> count { |item| item.n }",
    }) |use| {
        const source = try std.mem.concat(arena, u8, &.{ "let row: Record = {ok: true, n: 1, xs: [1]}\n", use, "\n" });
        try expectFirstCode(arena, source, "check.dynamic-boundary");
    }
}

test "checker edits only validate named Any values with a concrete propagating use" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const root = "let raw: Any = 1\n";
    for ([_]struct { source: []const u8, fix: ?[]const u8 }{
        .{ .source = root ++ "let n: Int = raw\n", .fix = ".require()?" },
        .{ .source = root ++ "let n = raw + 1\n", .fix = ".require(Int)?" },
        .{ .source = root ++ "if raw { print yes }\n", .fix = ".require(Bool)?" },
        .{ .source = root ++ "let n = raw + raw\n", .fix = null },
        .{ .source = "pure take(raw: Any) -> Int { let n: Int = raw; n }\n", .fix = null },
    }) |case| {
        const result = try zxsh.prepare(arena, "validation.xsh", case.source, .check);
        try testing.expect(result == .rejected);
        const finding = result.rejected.diagnostics[0];
        try testing.expectEqualStrings("check.dynamic-boundary", finding.code);
        if (case.fix) |expected| {
            const edit = finding.fix_edit orelse return error.TestUnexpectedResult;
            try testing.expectEqualStrings(expected, edit.replacement);
            const fixed = try std.mem.concat(arena, u8, &.{ case.source[0..edit.span.start], edit.replacement, case.source[edit.span.end..] });
            try testing.expect((try zxsh.prepare(arena, "validation.xsh", fixed, .check)) == .program);
        } else try testing.expect(finding.fix_edit == null);
    }
}

test "dynamic map narrowing is confined to the checked branch" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\for text in ["{}", "[]", "1"] {
        \\  let doc = json.decode(text)?
        \\  if doc is List[Any] {
        \\    print f"list {doc.len()}"
        \\  } else if doc is Map[Any] {
        \\    print f"map {doc.len()}"
        \\  } else {
        \\    print "other"
        \\  }
        \\}
        \\
    , &.{});
    try testing.expectEqualStrings("map 0\nlist 0\nother\n", ran.stdout);
    try expectDiagnostic(arena, "let doc = json.decode(\"{}\")?\nif doc is Map[Any] { print (doc.len()) }\nprint (doc.len())\n", "check.dynamic-boundary");
}

test "an entry guard cannot rely on an optional global written by a signal hook" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const entry = "var s: Path? = p\"/a\"\n";
    const guard = "if s == null { exit 2 }\nprint s.display()\n";
    const hook = "on USR1 [process] { s = null }\n";
    try expectDiagnostic(arena, entry ++ hook ++ guard, "compact.indexed-build");
    try expectDiagnostic(arena, entry ++ guard ++ hook, "compact.indexed-build");
    _ = try prepared(arena, entry ++ hook ++ "if s != null { print s.display() }\n");
    _ = try prepared(arena, entry ++ "var other: Path? = p\"/b\"\non USR1 [process] { other = null }\n" ++ guard);
}

test "loop head queries distinguish indexed loops from explicit enumeration" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source = try zxsh.Source.init(arena, "loops.xsh",
        \\for row, {name} in range(3) {}
        \\for {index: row, value: {name}} in range(3) |> enumerate() {}
        \\for i, word in words {}
    );
    for ([_][]const u8{ "for NAME in ITER", "for INDEX, NAME in ITER", "for row, NAME in range(N)", "for row, NAME in words" }, [_]usize{ 1, 2, 1, 0 }) |pattern, count| {
        try testing.expectEqual(count, (try grep.matches(arena, try grep.parse(arena, pattern), source)).len);
    }
}

test "format preserves indexed syntax and the layout of a list argument" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text =
        \\let words = set.from(
        \\  [
        \\    "x",
        \\    "y",
        \\  ],
        \\)
        \\
        \\for i, word in words.to_list() {
        \\  print $i $word
        \\}
        \\
    ;
    const source = try zxsh.Source.init(arena, "layout.xsh", text);
    const formatted = try @import("xsht_format.zig").format(arena, source, 120);
    try testing.expectEqualStrings(text, formatted orelse return error.TestUnexpectedResult);
}

test "set errors distinguish shorthand fields and removed module functions" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectDiagnostic(arena, "let bad = {name, \"b\"}\n", "parse.set-literal");
    try expectDiagnostic(arena, "let bad = set.add(set.from([1]), 2)\n", "check.removed-set-function");
    try expectDiagnostic(arena, "const bad: Set[Int] = set.from([\"a\"])\n", "check.type-mismatch");
}

test "migration fixes preserve indexed reads and decline unsafe rewrites" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const source =
        \\proc show(words: List[Str]) [io] {
        \\  var seen: Map[Bool] = {}
        \\  var flags: Map[Bool] = {}
        \\  var i = 0
        \\  while i < words.len() {
        \\    let word = words[i]
        \\    seen[word] = true  # store membership
        \\    flags[word] = false
        \\    print $i $word
        \\    i += 1
        \\  }
        \\  var j = 0
        \\  while j < words.len() {
        \\    let word = words[j]
        \\    print $word
        \\    j += 1
        \\  }
        \\  print $j (seen.keys().len()) (flags.len())
        \\}
        \\show(["a"])
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "case.xsh", .data = source });
    for ([_][]const u8{ "lint.prefer-for-index", "lint.prefer-set" }) |rule| {
        const result = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "lint", "--fix", "--only", rule, "case.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expect(result.term == .exited and result.term.exited <= 1);
    }
    const fixed = try tmp.dir.readFileAlloc(testing.io, "case.xsh", arena, .limited(4096));
    for ([_][]const u8{ "for i, word in words {", "while j < words.len()", "var seen: Set[Str] = set.empty()", "seen = seen.add(word)  # store membership", "seen.to_list().len()", "var flags: Map[Bool] = {}" }) |part| {
        try testing.expect(std.mem.indexOf(u8, fixed, part) != null);
    }
}

test "open record type patterns bind only a present field of the requested type" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure version_of(doc: Any) -> Int {
        \\  if let {version: v is Int, ..} = doc { v + 1 } else { -1 }
        \\}
        \\for text in ["{}", "{\"version\":3,\"other\":1}", "{\"version\":\"3\"}", "{\"version\":null}", "[]", "null", "true", "42"] {
        \\  print (version_of(json.decode(text)?))
        \\}
        \\let map_value: Map[Str, Int] = {version: 7}
        \\print (version_of(map_value))
        \\print (version_of({version: 8}))
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("-1\n4\n-1\n-1\n-1\n-1\n-1\n-1\n-1\n9\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try expectFirstCode(arena,
        \\let doc = json.decode("""{"version":3}""")?
        \\let version = if let {version: v is Int, ..} = doc { doc + 1 } else { 0 }
        \\
    , "check.dynamic-boundary");
    for ([_][]const u8{ "{version: v is Int}", "{version: v is Int, other, ..}" }) |pattern| {
        const source = try std.mem.concat(arena, u8, &.{
            "let doc = json.decode(\"{}\")?\nlet x = if let ", pattern, " = doc { v } else { 0 }\n",
        });
        try expectFirstCode(arena, source, "zxsh.unsupported");
    }
}

test "error constructors reject overlapping positional payloads and arguments after names" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const schema =
        \\error E = Pair(second: Str, first: Str) | Located(file: Path, message: Str) | Maybe(code: Int, other: Int?) | Triple(zulu: Int, mike: Str, alpha: Bool) | Nullable(a: Int?, b: Str?)
        \\
    ;
    const rejected = try zxsh.prepare(arena, "t.xsh", schema ++
        \\let second = "s"
        \\let first = "f"
        \\let a: E = .Pair(second, first)
        \\let b = E.Located(p"conf", "bad")
        \\let c = E.Maybe(1, null)
        \\let d = E.Triple(alpha: true, 1, "m")
        \\let e = E.Nullable(1, "text")
        \\
    , .run);
    try testing.expect(rejected == .rejected);
    const diagnostics = rejected.rejected.diagnostics;
    try testing.expectEqual(@as(usize, 6), diagnostics.len);
    for (diagnostics) |item| try testing.expectEqualStrings("check.positional-error-arguments", item.code);
    try testing.expectEqualStrings("pass `second` by name -> second:", diagnostics[0].help.?);
    try testing.expectEqualStrings("pass `message` by name -> message: ", diagnostics[1].additional_help[0]);
    try testing.expectEqualStrings("1", rejected.rejected.source.slice(diagnostics[3].span));
    try testing.expectEqualStrings("this fills `mike`", diagnostics[4].label);
    const ran = try runCounted(arena, schema ++
        \\let pair = E.Pair("s", first: "f")
        \\let triple: E = .Triple(1, "m", alpha: true)
        \\assert pair == E.Pair(first: "f", second: "s")
        \\assert triple == E.Triple(1, alpha: true, mike: "m")
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "match widening a Result to Result[Any] preserves success and failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc get(flag: Bool) -> Result[Int, Error] {
        \\  if flag { return Ok(5) }
        \\  error.fail("no value")?
        \\  Ok(0)
        \\}
        \\for flag in [true, false] {
        \\  let outcome: Result[Any, Error] = match "get" {
        \\    "get" => get(flag)
        \\    else => Ok(3)
        \\  }
        \\  match outcome {
        \\    Ok(value) => { print json.encode({value: value})? }
        \\    Err(failure) => { print $failure.message }
        \\  }
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("{\"value\":5}\nno value\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "archive pulls return truncated headers and invalid paths to the caller" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ root, "input.tar" });
    const script =
        \\proc inspect(location: Path) -> Result[Unit, Error] {
        \\  let entries = archive.list(location, .Tar)? |> collect()
        \\  print (entries.len())
        \\  Ok()
        \\}
        \\match inspect(env.get("INPUT")? as Path) {
        \\  Ok(_) => print "ok"
        \\  Err(e) => print (e.message)
        \\}
        \\
    ;
    for ([_]?[]const u8{ null, "12 path=a\x00b\n", "16 linkpath=c\x00d\n" }) |pax| {
        const tar = if (pax) |header| try @import("archive_list.zig").testTar(&.{
            .{ "PaxHeader", 'x', header }, .{ "item", '2', "" },
        }, 1024) else null;
        defer if (tar) |bytes| testing.allocator.free(bytes);
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "input.tar", .data = tar orelse "not an archive" });
        const ran = try runCounted(arena, script, &.{.{ "INPUT", path }});
        try testing.expectEqual(@as(u8, 0), ran.status);
        try testing.expectEqualStrings(if (pax == null) "Truncated: archive ended inside a header (offset 14)\n" else "paths cannot contain NUL bytes\n", ran.stdout);
        try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    }
}

test "archive listing retains ArchiveEntry and matches qualified entry kinds" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure label(kind: archive.EntryKind) -> Str {
        \\  match kind {
        \\    archive.EntryKind.Directory => "directory"
        \\    archive.EntryKind.File => "file"
        \\    else => "other"
        \\  }
        \\}
        \\proc entries_of(location: Path) -> Result[List[ArchiveEntry], Error] {
        \\  let entries = archive.list(location, .Tar)? |> collect()
        \\  Ok(entries)
        \\}
        \\tempdir dir {
        \\  fp"{dir}/item".write("hi")
        \\  let location = fp"{dir}/items.tar"
        \\  archive.create(location, dir, [p"item"], .Tar)?
        \\  for entry in entries_of(location)? {
        \\    print (label(entry.kind))
        \\    print (entry.path.display())
        \\  }
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("file\nitem\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "unix descriptor status describes the opened file kind" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let fd = unix.open_fd(fp"/dev/null")?
        \\defer unix.close_fd(fd)?
        \\let info = unix.fd_info(fd)?
        \\assert info.kind == "char"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "unix exec_env reports ENOEXEC instead of shell-falling-back" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\tempdir dir {
        \\  let executable = fp"{dir}/executable"
        \\  executable.write("exec-format\n")
        \\  executable.chmod(0o755)
        \\  let environment: Map[Str, Str] = {}
        \\  match unix.exec_env(process.command_argv(executable, [executable]), environment) {
        \\    Ok(_) => print "unexpected"
        \\    Err(failure) => print f"errno {failure.errno ?? -1}: {failure.message}"
        \\  }
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expect(std.mem.startsWith(u8, ran.stdout, "errno 8: Exec format error"));
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "temporary directory host errors carry facets without raw errno" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\match fs.tempdir_in(p"/definitely-missing-zxsh-parent") {
        \\  Ok(_) => print "unexpected"
        \\  Err(failure) => print f"errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message}"
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expect(std.mem.startsWith(u8, ran.stdout, "errno -1 notfound true: No such file or directory"));
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "a missing map entry supplies its set element type to the fallback" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\var kinds: Map[Str, Set[Str]] = {}
        \\for kind in ["read", "write", "read"] {
        \\  kinds = kinds.set("name", (kinds.get("name") ?? set.empty()).add(kind))
        \\}
        \\print ((kinds.get("name") ?? set.empty()).len())
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("2\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try expectDiagnostic(arena, "let missing = set.empty()\n", "check.local-inference");
}

test "inferred list literals widen to Any without weakening declared items" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let report: Any = {n: 7}
        \\print (json.encode({value: [true, report]})?)
        \\print (json.encode([report, true])?)
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("{\"value\":[true,{\"n\":7}]}\n[{\"n\":7},true]\n", ran.stdout);
    try expectDiagnostic(state.allocator(), "let report: Any = {n: 7}\nlet values: List[Bool] = [true, report]\n", "check.dynamic-boundary");
    try expectDiagnostic(state.allocator(), "let values = [true, 1]\n", "check.type-mismatch");
}

test "generic command arguments validate words and input at each call" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const plan = "pure plan(word, input) { process.command_argv(\"cat\", [\"cat\", word], stdin: input) }\n";
    const ran = try runCounted(arena, plan ++
        \\let _ = plan("text", b"data")
        \\let _ = plan(p"file", p"source")
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectDiagnostic(arena, plan ++ "let _ = plan(5, b\"data\")\n", "check.type-mismatch");
    try expectDiagnostic(arena, plan ++ "let _ = plan(\"text\", true)\n", "check.type-mismatch");
}

test "erased Record accepts inferred fields at return and argument boundaries" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure wrap(value) -> Record { {item: value} }
        \\pure pass(row: Record) -> Record { row }
        \\pure forward(value) -> Record { pass({item: value}) }
        \\print (json.encode(wrap(5))?)
        \\print (json.encode(forward("ok"))?)
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("{\"item\":5}\n{\"item\":\"ok\"}\n", ran.stdout);
}

test "generic splices constrain list parameters and typed rest arguments" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const extend = "pure extended(items, extra) { [@items, extra] }\n";
    const ran = try runCounted(arena, extend ++
        \\proc count(...words: List[Str]) { print (words.len()) }
        \\proc forward(...words) { count(@words) }
        \\forward("a", "b")
        \\assert extended([1], 2) == [1, 2]
        \\assert extended(["a"], "b") == ["a", "b"]
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("2\n", ran.stdout);
    try expectDiagnostic(arena, extend ++ "let _ = extended(5, 3)\n", "check.type-mismatch");
}

test "generic guard narrows optional UInt before widening it to Int" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Row = {value: UInt?}
        \\pure number(row) {
        \\  if row.value != null {
        \\    let n: Int = row.value
        \\    n
        \\  } else { -1 }
        \\}
        \\let some: Row = {value: 2}
        \\let none: Row = {value: null}
        \\assert number(some) == 2
        \\assert number(none) == -1
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "map comprehension keys inferred from fields are checked per call" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const index = "pure by_name(value) { {node.name: node for node in value.nodes} }\n";
    const ran = try runCounted(arena, index ++ "assert by_name({nodes: [{name: \"k\"}]}).get(\"k\")?.name == \"k\"\n", &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectDiagnostic(arena, index ++ "let _ = by_name({nodes: [{name: [1]}]})\n", "check.type-mismatch");
}

test "a diverging resource scope contributes only its explicit return" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc select(root: Path, value) [fs, error] {
        \\  with temporary = fs.tempdir_in(root)? {
        \\    let selected = {temporary: temporary.host_path()?, value: value}
        \\    return selected
        \\  }?
        \\}
        \\tempdir parent {
        \\  let result = select(parent, 3)?
        \\  assert result.value == 3
        \\  assert !result.temporary.exists()?
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "an incompatible inferred loop item fails at the callable application" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    try expectDiagnostic(state.allocator(),
        \\pure last_word(words) -> Str? {
        \\  var found = null
        \\  for word in words { found = word }
        \\  found
        \\}
        \\let _ = last_word([1])
        \\
    , "check.callable-mismatch");
}

test "inferred tempdir results preserve generic fields after cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\proc save(row) [fs, error] {
        \\  tempdir root {
        \\    let file = fp"{root}/item"
        \\    file.write(row.data)?
        \\    {root: root, data: file.read_text()?, tag: row.tag}
        \\  }
        \\}
        \\
    ;
    const ran = try runCounted(arena, source ++
        \\let a = save({data: "text", tag: 5})?
        \\let b = save({data: b"bytes", tag: "tag"})?
        \\assert a.tag == 5 and a.data == "text"
        \\assert b.tag == "tag" and b.data == "bytes"
        \\assert !a.root.exists()? and !b.root.exists()?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectDiagnostic(arena, source ++ "let _ = save({data: 5, tag: 1})\n", "check.callable-mismatch");
}

test "generic record branches keep extra fields through an empty view" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure overlay(options) {
        \\  if options.name == "" { {} } else { {key: options.name} }
        \\}
        \\print (json.encode(overlay({name: "a"}))?)
        \\print (json.encode(overlay({name: ""}))?)
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("{\"key\":\"a\"}\n{}\n", ran.stdout);
    const invalid =
        \\proc probe(options) {
        \\  let overlay = if options.name == "" { {key: options.name} } else { {} }
        \\  let _ = overlay
        \\}
        \\
    ;
    const result = try zxsh.prepare(arena, "probe.xsh", invalid, .run);
    try testing.expect(result == .rejected);
    const diagnostics = result.rejected.diagnostics;
    try testing.expectEqual(@as(usize, 3), diagnostics.len);
    for (diagnostics, [_][]const u8{ "check.schema-field", "check.type-mismatch", "check.type-mismatch" }, [_][]const u8{ "{}", "{}", "{ {} }" }) |d, code, span| {
        try testing.expectEqualStrings(code, d.code);
        try testing.expectEqualStrings(span, invalid[d.span.start..d.span.end]);
    }
}

test "a generic socket address is checked at its caller" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source = "proc send(fd: Int, target) [net, process, error] { linux.connect(fd, target) }\n";
    _ = try prepared(arena, source ++ "let _ = send(-1, {family: \"unix\", address: \"/tmp/x\"})\nlet _ = send(-1, b\"raw\")\n");
    try expectDiagnostic(arena, source ++ "let _ = send(-1, 5)\n", "check.type-mismatch");
}

test "a declared record result checks the width of each generic update" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const update =
        \\type Row = {done: Bool, n: Int}
        \\pure mark(row) -> Row { {...row, done: true} }
        \\
    ;
    const ran = try runCounted(arena, update ++ "print (json.encode(mark({done: false, n: 3, extra: 5}))?)\n", &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("{\"done\":true,\"extra\":5,\"n\":3}\n", ran.stdout);
    try expectDiagnostic(arena, update ++ "let _ = mark({done: false, n: \"bad\"})\n", "check.operator-type");
}

test "generic record captures reject mutable and computed globals at the read" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const read = "pure read(row) -> Int { let ignored = row.anchor; marker.value.bit_or(0) }\nprint $read({anchor: 1})\n";
    const ran = try runCounted(arena, "let marker = {value: 1}\n" ++ read, &.{});
    try testing.expectEqualStrings("1\n", ran.stdout);
    for ([_][]const u8{
        "var marker = {value: 1}\n" ++ read,
        "type Marker = {value: Int}\npure make() -> Marker { {value: 1} }\nlet marker = make()\n" ++ read,
    }) |source| {
        const result = try zxsh.prepare(arena, "capture.xsh", source, .run);
        try testing.expect(result == .rejected);
        const diagnostic = result.rejected.diagnostics[0];
        try testing.expectEqualStrings("compact.indexed-build", diagnostic.code);
        try testing.expectEqualStrings("marker", source[diagnostic.span.start..diagnostic.span.end]);
    }
}

test "generic process.which selects an overload at each application" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source = "proc locate(name) [process] { process.which(name) }\n";
    const result = try zxsh.prepare(arena, "which.xsh", source ++ "let a = locate(\"sh\")\nlet b = locate(p\"sh\")\n", .run);
    try testing.expect(result == .program);
    try expectDiagnostic(arena, source ++ "let a = locate(7)\n", "check.callable-mismatch");
    try expectDiagnostic(arena, source ++ "let input: Any = \"sh\"\nlet a = locate(input)\n", "check.callable-mismatch");
}

test "generic Ok branches preserve nullable map values" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source = "pure lookup(row) -> Str? { if let Ok(text) = row.values.get(\"name\") { text } else { null } }\n";
    const ran = try runCounted(arena, source ++
        \\let text: Map[Str] = {name: "present"}
        \\let nullable: Map[Str?] = {name: null}
        \\assert lookup({values: text}) == "present"
        \\assert lookup({values: nullable}) == null
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectDiagnostic(arena, source ++ "let numbers: Map[Int] = {name: 1}\nlet _ = lookup({values: numbers})\n", "check.callable-mismatch");
}

test "inferred list spread mismatch uses the whole spread span" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source = "let xs = [1, @[\"x\"]]\n";
    switch (try zxsh.prepare(state.allocator(), "spread.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
            try testing.expectEqualStrings("@[\"x\"]", source[r.diagnostics[0].span.start..r.diagnostics[0].span.end]);
        },
    }
}

test "inferred list literals infer empty splices independently" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let inferred = [@[], "x"]
        \\assert inferred == ["x"]
        \\let nested = [1, @[@[], 2]]
        \\assert nested == [1, 2]
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "empty spread-only lists defer item inference" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc main() {
        \\  let empty = [@[], @[]]
        \\  assert empty == []
        \\  assert empty + ["ready"] == ["ready"]
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "shape stages take methods, key stages take call keys, and text converts with as" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type P = {n: Int, s: Str}
        \\pure k(p: P) -> Str { p.s }
        \\pure m(p: P, d: Int) -> Int { p.n % d }
        \\let ps = [P(n: 1, s: "b"), P(n: 2, s: "a"), P(n: 3, s: "b")]
        \\assert ("-12".split("") |> drop(1).join("")) == "12"
        \\assert ([1, 2, 3, 4] |> drop(2).len()) == 2
        \\let groups = ps |> group-by k(.) |> sort-by .key
        \\assert groups[0].key == "a"
        \\let parity = ps |> group-by m(., 2) |> sort-by .key
        \\assert parity[0].key == 0
        \\assert (ps |> unique-by k(.)).len() == 2
        \\let offset = -("12" as Int)
        \\assert offset == -12
        \\assert " 0x1_0" as Int == 16
        \\assert "9" as UInt == 9
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const failed = try runCounted(state.allocator(), "let v = \"5x\" as Int\nprint $v\n", &.{});
    try testing.expectEqual(@as(u8, 3), failed.status);
}

test "a failing deferred call in a Result proc becomes its Err at the call" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const release =
        \\error Stop = Bad(message: Str)
        \\proc release(x: Int) [error] -> Result[Unit] {
        \\  return Err(Stop.Bad(message: "not released")) when x == 2
        \\  Ok()
        \\}
        \\
    ;
    const propagated = try runCounted(arena, release ++
        \\proc d(x: Int) [error] -> Result[Int] {
        \\  defer release(x)
        \\  Ok(x)
        \\}
        \\let v = d(2)?
        \\print $v
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), propagated.status);
    try testing.expect(std.mem.startsWith(u8, propagated.stderr, "err: Stop.Bad: not released\n"));
    try testing.expect(std.mem.indexOf(u8, propagated.stderr, "at t.xsh:7:9-7:19\n") != null);
    try testing.expect(std.mem.indexOf(u8, propagated.stderr, "1. proc d at t.xsh:10:9-10:13") != null);
    try testing.expectEqual(@as(u64, 0), propagated.stats.live_bytes);
    const caught = try runCounted(arena, release ++
        \\proc d(x: Int) [error] -> Result[Int] {
        \\  defer release(x)
        \\  Ok(x)
        \\}
        \\if let Err(e) = d(2) { print "caught" }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), caught.status);
    try testing.expectEqualStrings("caught\n", caught.stdout);
    try testing.expectEqual(@as(u64, 0), caught.stats.live_bytes);
}

test "a Result[Bool] condition propagates its failure from a proc" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\error Stop = Bad(message: Str)
        \\proc ready(x: Int) [error] -> Result[Bool] {
        \\  return Err(Stop.Bad(message: "unready")) when x == 2
        \\  Ok(x == 1)
        \\}
        \\proc check(x: Int) [error] -> Result[Str] {
        \\  if ready(x) { return Ok("yes") }
        \\  Ok("no")
        \\}
        \\print (check(1)?)
        \\print (check(0)?)
        \\if let Err(e) = check(2) { print "failed" }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("yes\nno\nfailed\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "try captures Unit results as statement propagation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error LocalError = Failed(message: Str)
        \\proc check() [error] -> Unit { assert false }
        \\proc wrapped() [error] -> Result[Unit] { assert false }
        \\proc unit_fail() [] -> Result[Unit, LocalError] { Err(LocalError.Failed(message: "unit")) }
        \\let direct: Result[Unit] = try { check() }
        \\let result: Result[Unit] = try { wrapped() }
        \\let failure: Result[Unit, LocalError] = try { unit_fail() }
        \\let success: Result[Unit] = try { assert true }
        \\print ${direct is Err(_)} ${result is Err(_)} ${failure is Err(LocalError.Failed)} ${success is Ok(_)}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("true true true true\n", ran.stdout);
    try expectFirstCode(state.allocator(), "let tail: Result[Unit] = try { false }\n", "check.bool-statement");
}

test "map membership constrains an indexed list before its first assignment" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const prefix =
        \\pure has(table: Map[Int]) -> Bool {
        \\  var aliases = []
        \\  var found = false
        \\  for i in [0, 1] {
        \\    if i == 1 { found = aliases[0] in table }
        \\    aliases =
    ;
    const suffix =
        \\
        \\  }
        \\  found
        \\}
        \\print ${has({a: 1})}
        \\
    ;
    const ran = try runCounted(state.allocator(), prefix ++ " [\"a\"]" ++ suffix, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("true\n", ran.stdout);
    try expectFirstCode(state.allocator(), prefix ++ " [3]" ++ suffix, "check.type-mismatch");
}

test "try catches subject propagation while if let handles a plain Err" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error LocalError = Failed(message: Str)
        \\pure number(ok: Bool) -> Result[Int] {
        \\  if ok { return Ok(7) }
        \\  Err(LocalError.Failed(message: "failed"))
        \\}
        \\var n = 0
        \\let done: Result[Unit] = try {
        \\  if let Ok(value) = number(true) { n = value }
        \\  if let Ok(value) = number(false) { n = value } else { n += 1 }
        \\  if let Ok(value) = number(number(false)? == 7) { n = value } else { n = 9 }
        \\  n += 10
        \\}
        \\print $n ${done is Err(_)}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("8 true\n", ran.stdout);
    try expectFirstCode(state.allocator(), "let done: Result[Unit] = try { if let Ok(_) = true { assert false }; assert true }\n", "check.pattern-type");
}

test "pure Result conditions short circuit and propagate failures through the declared or inferred return" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\error Stop = Bad(message: Str)
        \\pure ready(x: Int) -> Result[Bool] {
        \\  return Err(Stop.Bad(message: "bad")) when x == 2
        \\  Ok(x == 1)
        \\}
        \\pure choose(x: Int) {
        \\  if ready(x) or ready(2) { return Ok(3) }
        \\  Ok(4)
        \\}
        \\pure check(x: Int) -> Result[Unit] {
        \\  if ! ready(x) and ready(2) { return Ok() }
        \\  Ok()
        \\}
        \\pure typed() -> Result[Bool, Stop] { Err(Stop.Bad(message: "typed")) }
        \\pure same() -> Result[Int, Stop] {
        \\  return Ok(1) unless typed()
        \\  Ok(0)
        \\}
        \\pure broad() -> Result[Int] {
        \\  if true and typed() { return Ok(1) }
        \\  Ok(0)
        \\}
        \\pure text() -> Result[Bool, Str] { Err("text") }
        \\pure explicit() -> Result[Int, Str] {
        \\  if ! text()? { return Ok(1) }
        \\  Ok(0)
        \\}
        \\pure implicit() -> Result[Int, Str] {
        \\  if false or text() { return Ok(1) }
        \\  Ok(0)
        \\}
        \\pure process_ready() -> Result[Bool, ProcessError] { Err(ProcessError.NotFound(message: "missing", status: null)) }
        \\pure process_check() -> Result[Int] {
        \\  if process_ready() { return Ok(1) }
        \\  Ok(0)
        \\}
        \\print (choose(1)?)
        \\if let Err(e) = choose(0) { print $e.message }
        \\check(1)?
        \\if let Err(e) = check(0) { print $e.message }
        \\if let Err(Stop.Bad {message}) = same() { print $message }
        \\if let Err(e) = broad() { print $e.message }
        \\if let Err(e) = explicit() { print $e }
        \\if let Err(e) = implicit() { print $e }
        \\if let Err(e) = process_check() { print $e.message }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("3\nbad\nbad\ntyped\ntyped\ntext\ntext\nmissing\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "pure Result conditions require compatible return contexts" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const prelude = "pure ready() -> Result[Bool] { Ok(true) }\n";
    try expectFirstCode(arena, prelude ++ "pure check() -> Bool { if true and ready() { return true }\n false }\n", "check.try-context");
    try expectFirstCode(arena, prelude ++ "pure check() { if ready() { return true }\n false }\n", "check.try-context");
    try expectFirstCode(arena, prelude ++ "pure check() -> Result[Int, Str] { if ready() { return Ok(1) }\n Ok(0) }\n", "zxsh.unsupported");
    try expectFirstCode(arena,
        \\error Stop = Bad(message: Str)
        \\error Other = Bad(message: Str)
        \\pure ready() -> Result[Bool, Stop] { Err(Stop.Bad(message: "bad")) }
        \\pure check() -> Result[Int, Other] {
        \\  if ! ready() { return Ok(1) }
        \\  Ok(0)
        \\}
        \\
    , "zxsh.unsupported");
}

test "record lists refine differing empty fields" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\for row in [{vars: {}}, {vars: {P: "1"}}] { print "row" }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("row\nrow\n", ran.stdout);
}

test "negated Result conditions in a proc propagate and branch on the value" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(), "proc ready(value: Bool) [error] -> Result[Bool] { Ok(value) }\nproc check(value: Bool) [error] -> Result[Unit] {\n  if ! ready(value) { print \"no\" }\n  Ok()\n}\ncheck(true)?\ncheck(false)?\nprint \"done\"\n", &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("no\ndone\n", ran.stdout);
}

test "Result comparisons diagnose the wrapped operand instead of the plain value" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const subject = "p\"/tmp\".exists()";
    const cases = [_]struct { condition: []const u8, message: []const u8, label: []const u8 }{
        .{ .condition = subject ++ " == false", .message = "not a plain Bool", .label = "this is a Result, not its value" },
        .{ .condition = "null != " ++ subject, .message = "not an optional", .label = "a Result is never null; it holds a value or an error" },
        .{ .condition = subject ++ " < false", .message = "not a plain Bool", .label = "this is a Result, not its value" },
    };
    for (cases) |case| {
        const source = try std.fmt.allocPrint(arena, "if {s} {{ print \"no\" }}\n", .{case.condition});
        switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
                const diagnostic = result.diagnostics[0];
                try testing.expectEqualStrings("check.type-mismatch", diagnostic.code);
                try testing.expectEqualStrings(subject, result.source.slice(diagnostic.span));
                try testing.expectEqualStrings(case.label, diagnostic.label);
                try testing.expect(std.mem.endsWith(u8, diagnostic.message, case.message));
                try testing.expectEqualStrings("unwrap it with `" ++ subject ++ "?` (propagate), `" ++ subject ++ " ?? false` (recover), or `match`", diagnostic.help.?);
            },
        }
    }
}

test "arithmetic reports the Result operand on either side" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{ "1 + parsed", "parsed * 2" }) |expression| {
        const source = try std.fmt.allocPrint(arena, "let parsed = \"4\".parse_int()\nlet next = {s}\n", .{expression});
        const result = try zxsh.prepare(arena, "result.xsh", source, .check);
        try testing.expect(result == .rejected);
        try testing.expectEqual(@as(usize, 1), result.rejected.diagnostics.len);
        const diagnostic = result.rejected.diagnostics[0];
        try testing.expectEqualStrings("parsed", result.rejected.source.slice(diagnostic.span));
        if (std.mem.startsWith(u8, expression, "parsed")) {
            try testing.expectEqualStrings("check.operator-type", diagnostic.code);
            try testing.expectEqualStrings("unwrap the Result with `?` or `??` before using its value", diagnostic.note.?);
        } else {
            try testing.expectEqualStrings("check.type-mismatch", diagnostic.code);
            try testing.expectEqualStrings("this is a Result, not its value", diagnostic.label);
            try testing.expect(std.mem.indexOf(u8, diagnostic.help.?, "`parsed ?? 0`") != null);
        }
    }
}

test "Result field access points at the wrapped scope tail" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\let out = cd (p"/tmp") {
        \\  env ({A: "1"}) {
        \\    run.capture --text echo hi
        \\  }
        \\}?
        \\let stdout = out.stdout
    ;
    const result = try zxsh.prepare(state.allocator(), "result.xsh", source, .check);
    try testing.expect(result == .rejected);
    const finding = result.rejected.diagnostics[0];
    try testing.expectEqualStrings("check.field-access", finding.code);
    try testing.expectEqualStrings("`out` is a Result[Record, Error], not a record", finding.label);
    try testing.expectEqualStrings("}", result.rejected.source.slice(finding.secondary[0].span));
    try testing.expectEqualStrings("add `?` here", finding.secondary[0].label);
    const edit = finding.fix_edit.?;
    try testing.expectEqualStrings("?", edit.replacement);
    const fixed = try std.fmt.allocPrint(state.allocator(), "{s}?{s}", .{ source[0..edit.span.start], source[edit.span.end..] });
    try testing.expect((try zxsh.prepare(state.allocator(), "result.xsh", fixed, .check)) == .program);
}

test "match type arms cannot establish an erased nominal identity" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "pattern.xsh",
        \\nominal type Item = {id: Str}
        \\let raw: Any = {id: "a"}
        \\match raw {
        \\  item is Item => print item.id
        \\  else => print "other"
        \\}
    , .check);
    try testing.expect(result == .rejected);
    try testing.expectEqual(@as(usize, 1), result.rejected.diagnostics.len);
    const diagnostic = result.rejected.diagnostics[0];
    try testing.expectEqualStrings("check.pattern-type", diagnostic.code);
    try testing.expectEqualStrings("this test could only compare fields", diagnostic.label);
}

test "utils cache requires a concrete callback even through a collection" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{ "render, [null]", "fn: alias", "record.callback, [1]", "callbacks[0], [1]" }) |arguments| {
        const source = try std.fmt.allocPrint(arena,
            "pure render(x) {{ x }}\nlet alias = render\nlet record = {{callback: render}}\nlet callbacks = [render]\nlet out = utils.cache({s})\n",
            .{arguments});
        const result = try zxsh.prepare(arena, "cache.xsh", source, .check);
        try testing.expect(result == .rejected);
        const diagnostic = result.rejected.diagnostics[0];
        try testing.expectEqualStrings("check.callable-mismatch", diagnostic.code);
        try testing.expect(std.mem.indexOf(u8, diagnostic.message, "type parameter T0 of generic `render`") != null);
    }
}

test "constructor patterns diagnose a call with an unknown return type without offering a fix" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "unknown-match.xsh",
        \\proc read_page() -> Result[nosuch.Page] { return 1 }
        \\let answer = match read_page() {
        \\  Ok(answer) => answer
        \\  Err(error) => { exit 4 }
        \\}
    , .check);
    try testing.expect(result == .rejected);
    var patterns: usize = 0;
    for (result.rejected.diagnostics) |finding| {
        if (!std.mem.eql(u8, finding.code, "check.pattern-type")) continue;
        try testing.expect(finding.fix_edit == null);
        try testing.expect(finding.help == null);
        patterns += 1;
    }
    try testing.expectEqual(@as(usize, 2), patterns);
}

test "constructor patterns on plain values report the subject type without cascading to arm bindings" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "plain-match.xsh",
        \\proc f() -> Int { 3 }
        \\match f() {
        \\  Ok(value) => print f"{value}"
        \\  Err(problem) => print f"{problem.message}"
        \\}
    , .check);
    try testing.expect(result == .rejected);
    try testing.expectEqual(@as(usize, 2), result.rejected.diagnostics.len);
    for (result.rejected.diagnostics) |finding| {
        try testing.expectEqualStrings("check.pattern-type", finding.code);
        try testing.expectEqualStrings("the matched value has type Int, not Result", finding.label);
    }
}

test "guarded method calls diagnose plain Path receivers at the full access" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "guarded-path.xsh",
        \\let entry = p"/data/sub.txt"
        \\let name = entry.relative_to(p"/data")?.display()
    , .check);
    try testing.expect(result == .rejected);
    const finding = result.rejected.diagnostics[0];
    try testing.expectEqualStrings("check.null-safe-field", finding.code);
    try testing.expectEqualStrings("entry.relative_to(p\"/data\")?.display()", result.rejected.source.slice(finding.span));
}

test "stream pulls cannot propagate Error from a narrow Result procedure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const declarations =
        \\error Narrow = Bad
        \\stream numbers() [error] -> Stream[Int] { yield "x".parse_int()? }
        \\stream steady() [] -> Stream[Int] { yield 1 }
    ;
    for ([_][]const u8{ "numbers", "steady" }, [_][]const u8{ "Narrow", "Error" }) |producer, failure| {
        const source = try std.fmt.allocPrint(arena, "{s}\nproc total() -> Result[Int, {s}] {{ Ok({s}() |> collect() |> len()) }}\n", .{ declarations, failure, producer });
        const result = try zxsh.prepare(arena, "stream-pull.xsh", source, .check);
        if (std.mem.eql(u8, failure, "Narrow")) {
            try testing.expect(result == .rejected);
            try testing.expectEqualStrings("check.try-error", result.rejected.diagnostics[0].code);
        } else {
            try testing.expect(result == .program);
        }
    }
}

test "list match reachability counts only unguarded length coverage" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "list-match.xsh",
        \\pure select(values: List[Int]) -> Int {
        \\  match values {
        \\    [..] if false => 1
        \\    [] => 2
        \\    [_, ..] => 3
        \\    else => 4
        \\  }
        \\}
    , .check);
    try testing.expect(result == .rejected);
    try testing.expectEqual(@as(usize, 1), result.rejected.diagnostics.len);
    const diagnostic = result.rejected.diagnostics[0];
    try testing.expectEqualStrings("check.unreachable-match-arm", diagnostic.code);
    try testing.expectEqual(.warn, diagnostic.severity);
    try testing.expect(std.mem.startsWith(u8, result.rejected.source.slice(diagnostic.span), "else"));
}

test "a loop accepts grouping around a collect stage but rejects it around sort" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena, "for x in ([2, 1] |> sort |> collect()) { print $x }\n", &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("1\n2\n", ran.stdout);
    const source = "for x in ([2, 1] |> sort) { print $x }\n";
    switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
            try testing.expectEqualStrings("check.redundant-parens", result.diagnostics[0].code);
        },
    }
}

test "one grouping pair separates two structured pipelines" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{
        "let rows = ([1] |> map .) |> zip([2])\n",
        "let rows = ([1] |> sort()) |> map .\n",
        "let rows = ([1] |> enumerate()) |> map .\n",
    }) |source| switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    };
    const rejected = [_]struct { source: []const u8, grouping: []const u8 }{
        .{ .source = "let rows = (([1] |> sort())) |> map .\n", .grouping = "([1] |> sort())" },
        .{ .source = "let rows = ([1]) |> sort()\n", .grouping = "([1])" },
        .{ .source = "let rows = ([1] |> sort())\n", .grouping = "([1] |> sort())" },
        .{ .source = "let count = ([1] |> sort()) |> len()\n", .grouping = "([1] |> sort())" },
    };
    for (rejected) |case| switch (try zxsh.prepare(arena, "t.xsh", case.source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
            try testing.expectEqualStrings("check.redundant-parens", result.diagnostics[0].code);
            try testing.expectEqualStrings(case.grouping, result.source.slice(result.diagnostics[0].span));
        },
    };
}

test "a method call on a parenthesized command argument is rejected like XSH" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{
        "let xs = [\"a\", \"b\"]\nprint (xs |> drop(1)).join(\"\")\n",
        "print (\"a\").len()\n",
    }) |source| {
        switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                try testing.expectEqualStrings("parse.command-call-expr", r.diagnostics[0].code);
            },
        }
    }
    const inside = try runCounted(arena, "let xs = [\"a\", \"b\"]\nprint (xs.join(\"-\"))\n", &.{});
    try testing.expectEqual(@as(u8, 0), inside.status);
    try testing.expectEqualStrings("a-b\n", inside.stdout);
}

test "a postfix question does not hide a proc command diagnostic" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source = "proc compile(src: Bytes) -> Result[Unit] { return Ok() }\ncompile (b\"x\") ?\n";
    const result = try zxsh.prepare(state.allocator(), "t.xsh", source, .run);
    try testing.expect(result == .rejected);
    try testing.expectEqual(@as(usize, 1), result.rejected.diagnostics.len);
    const diagnostic = result.rejected.diagnostics[0];
    try testing.expectEqualStrings("check.proc-command-syntax", diagnostic.code);
    try testing.expectEqualStrings("compile (b\"x\") ?", result.rejected.source.slice(diagnostic.span));
}

test "a captured run propagates after its final grouped argument" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let value = "argument"
        \\let spaced = run.text /usr/bin/printf "%s" (value) ?
        \\let joined = run.text /usr/bin/printf "%s" (value)?
        \\assert spaced == "argument"
        \\assert joined == spaced
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "removed run qualifiers diagnose an edit preserving the result form" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{
        "run.builtin true\n",
        "let status = run.builtin.status false\n",
        "let output = run.builtin.capture --bytes /usr/bin/printf hello\n",
        "let output = run.builtin.stream --text /usr/bin/printf hello ?\n",
    }) |source| switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("parse.compatibility-vocabulary", r.diagnostics[0].code);
            const edit = r.diagnostics[0].migration_edit orelse return error.TestUnexpectedResult;
            try testing.expectEqualStrings(".builtin", r.source.slice(edit.span));
            try testing.expectEqualStrings("", edit.replacement);
        },
    };
}

test "removed vocabulary edits preserve shorthand labels and reject shadowed args" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\pure take(ARGV: List[Str]) -> Int { ARGV.len() }
        \\let object = {ARGV}
        \\print $ARGV.len()
        \\print ${take(ARGV:)} ${object.ARGV.len()} ${"é".count_bytes()} # ARGV
    ;
    const checked = try zxsh.prepare(arena, "vocabulary.xsh", source, .check);
    try testing.expect(checked == .rejected);
    const rejected = checked.rejected;
    const handlers = @import("handler_tools.zig");
    try testing.expect(handlers.migrationOnly(rejected.diagnostics));
    const edits = try arena.alloc(zxsh.diag.SourceEdit, rejected.diagnostics.len);
    for (rejected.diagnostics, edits) |finding, *edit| edit.* = finding.migration_edit.?;
    const rewritten = (try handlers.applyEdits(arena, source, edits)).?;
    try testing.expectEqualStrings(
        \\pure take(ARGV: List[Str]) -> Int { ARGV.len() }
        \\let object = {ARGV: args}
        \\print $args.len()
        \\print ${take(ARGV: args)} ${object.ARGV.len()} ${"é".byte_len()} # ARGV
    , rewritten);
    const shadowed = try zxsh.prepare(arena, "shadowed.xsh", "proc inspect(args: List[Str]) [] { let old = ARGV }\ninspect([])\n", .check);
    try testing.expect(shadowed == .rejected);
    try testing.expect(!handlers.migrationOnly(shadowed.rejected.diagnostics));
}

test "guarded byte length returns null for an absent string" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure width(value: Str?) -> Int? { value?.byte_len() }
        \\assert width(null) == null
        \\assert width("é") == 2
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "grep preserves order and shape in grouped pattern tests" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text =
        \\let forward = 1 is (1 | 2)
        \\let reverse = 1 is (2 | 1)
        \\let nested = [1] is ([1] | [2])
    ;
    const source = try zxsh.Source.init(arena, "patterns.xsh", text);
    const query = try grep.parse(arena, "SUBJECT is (1 | 2)");
    try testing.expect(query == .expression);
    const found = try grep.matches(arena, query, source);
    try testing.expectEqualSlices(u32, &.{@intCast(std.mem.indexOf(u8, text, "1 is").?)}, found);
    const nested = try grep.parse(arena, "SUBJECT is ([1] | [2])");
    try testing.expect(nested == .expression);
    try testing.expectEqual(@as(usize, 1), (try grep.matches(arena, nested, source)).len);
    const ran = try runCounted(arena, text ++ "\nassert forward and reverse and nested\n", &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "wire enum string concatenation is both executable and searchable" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const text = "enum State: Str { Ready = \"rea\" + \"dy\", Empty = \"\" }\nprint $Ready\n";
    const ran = try runCounted(arena, text, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("ready\n", ran.stdout);
    const source = try zxsh.Source.init(arena, "wire.xsh", text);
    const query = try grep.parse(arena, "LEFT + RIGHT");
    const found = try grep.matches(arena, query, source);
    try testing.expectEqualSlices(u32, &.{@intCast(std.mem.indexOf(u8, text, "\"rea\"").?)}, found);
}

test "refactor rewrites only retries with the selected filter order" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const input =
        "let a = retry [0ms] on (F.Busy | F.Timeout) { fetch(\"café\")? }\n" ++
        "let b = retry [0ms] on (F.Timeout | F.Busy) { fetch(\"other\")? }\n";
    const source = try zxsh.Source.init(arena, "retry.xsh", input);
    const pattern = try grep.parse(arena, "retry [DELAY] on (F.Busy | F.Timeout) { fetch(ARG)? }");
    const edits = try grep.replacements(arena, pattern, "retry [DELAY] on (F.Busy | F.Timeout) { load(ARG)? }", source);
    try testing.expectEqual(@as(usize, 1), edits.len);
    try testing.expectEqualStrings("retry [0ms] on (F.Busy | F.Timeout) { load(\"café\")? }", edits[0].replacement);
}

test "a rejected zero exit remains a successful Status in the error payload" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let result: Result[Unit, Error] = try {
        \\  let status = run.status --accept=[1] /bin/sh -c "exit 0"
        \\}
        \\match result {
        \\  Err(failure) => {
        \\    match failure {
        \\      ProcessError.UnexpectedExit {status: child} => {
        \\        guard child != null else { exit 99 }
        \\        assert child.ok
        \\        assert child.exit_code()? == 0
        \\      }
        \\      else => exit 98
        \\    }
        \\  }
        \\  else => exit 97
        \\}
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "numeric as conversion rejects unsupported type pairs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for ([_][]const u8{ "let n = 5\nlet v = n as Int\n", "let n = 5.0\nlet v = n as UInt\n" }) |source| {
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                try testing.expectEqualStrings("check.conversion", r.diagnostics[0].code);
            },
        }
    }
}

test "as checks named and optional targets before attempting propagation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\let field = "4"
        \\let a = field as Int?
        \\let b = field as Bool
        \\field as root
    ;
    switch (try zxsh.prepare(state.allocator(), "as.xsh", source, .check)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 3), r.diagnostics.len);
            try testing.expectEqualStrings("check.conversion", r.diagnostics[0].code);
            try testing.expectEqualStrings("check.conversion", r.diagnostics[1].code);
            try testing.expectEqualStrings("check.unknown-type", r.diagnostics[2].code);
        },
    }
}

test "compound map assignment updates present keys and fails on a missing key" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\var m: Map[Str] = {a: "x"}
        \\m["a"] += "y"
        \\var l: Map[List[Int]] = {a: [1]}
        \\l["a"] += [2]
        \\var n: Map[Int] = {a: 7}
        \\n["a"] *= 3
        \\n["a"] /= 2
        \\n["a"] %= 4
        \\assert m["a"] == "xy"
        \\assert l["a"] == [1, 2]
        \\assert n["a"] == 2
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const missing = try runCounted(arena, "var values: Map[Int, Int] = {}\nvalues[5] += 1\n", &.{});
    try testing.expectEqual(@as(u8, 3), missing.status);
    try testing.expectEqual(@as(u64, 0), missing.stats.live_bytes);
}

test "inferred division and subtraction retain their operand domains" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure divide(a, b) { a / b }
        \\pure subtract(a, b) { a - b }
        \\pure relay(a, b) { divide(a, b) }
        \\pure remove(values) { values - set.from([1, 2]) }
        \\let source = set.from([1, 2, 3, 4])
        \\let remaining = subtract(source, set.from([3, 4]))
        \\assert remaining == set.from([1, 2])
        \\assert source == set.from([1, 2, 3, 4])
        \\assert remove(source) == set.from([3, 4])
        \\assert divide(4s, 2s) == 2
        \\assert divide(4s, 2) == 2s
        \\assert relay(8, 2) == 4
        \\assert divide(9.0, 3.0) == 3.0
        \\assert subtract(4s, 2s) == 2s
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    for ([_][]const u8{
        "pure divide(a, b) { a / b }\nprint \"must not run\"\nlet bad = divide(1, true)\n",
        "pure subtract(a, b) { a - b }\nprint \"must not run\"\nlet bad = subtract([1], [2])\n",
    }) |source| {
        const invalid = try zxsh.prepare(arena, "bad-arithmetic.xsh", source, .run);
        try testing.expect(invalid == .rejected);
        try testing.expectEqualStrings("check.operator-type", invalid.rejected.diagnostics[0].code);
    }
}

test "annotated Unit bindings preserve globals and verifier checks" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\pure noop(value) { }
        \\let first: Unit = noop(1)
        \\let second: Unit = noop("text")
        \\let boxed: Any = noop(1)
        \\proc inspect() { let seen: Unit = first }
        \\inspect()
        \\
    ;
    const ran = try runCounted(arena, source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const before = try runCounted(arena,
        \\inspect()
        \\let later: Unit = noop(1)
        \\pure noop(value) { }
        \\proc inspect() { let seen: Unit = later }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), before.status);
    try testing.expect(std.mem.indexOf(u8, before.stderr, "unknown captured name `later`") != null);

    const program = try prepared(arena, source);
    const globals = try arena.dupe(ir.Type, program.global_types);
    globals[1] = @enumFromInt(0x7fffffff);
    var invalid_type = program;
    invalid_type.global_types = globals;
    try expectRejected(arena, invalid_type, "global type outside the type table");
    const instructions = try arena.dupe(ir.Inst, program.code);
    var integer: ?u32 = null;
    var changed = false;
    for (instructions) |*instruction| {
        if (instruction.op == .const_int and integer == null) integer = instruction.a;
        if (instruction.op == .store_global and instruction.a == 1) {
            instruction.b = integer orelse return error.TestUnexpectedResult;
            changed = true;
            break;
        }
    }
    try testing.expect(changed);
    var invalid_store = program;
    invalid_store.code = instructions;
    try expectRejected(arena, invalid_store, "bad store_global");
}

test "inferred fallback preserves outer optional and Result distinctions" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure fallback(value, backup) { value ?? backup }
        \\pure relay(value, backup) { fallback(value, backup) }
        \\let failed: Result[Int, Str] = Err("kept")
        \\let present: Result[Int, Str]? = failed
        \\let missing: Result[Int, Str]? = null
        \\let good: Result[Int, Str] = Ok(7)
        \\let nullable: Result[Int?, Str] = Ok(null)
        \\assert relay(present, Ok(0)) == failed
        \\assert relay(failed, 0) == 0
        \\assert relay(good, 0) == 7
        \\assert relay(missing, good) == good
        \\assert relay(nullable, 3) == null
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const invalid = try zxsh.prepare(arena, "bad-fallback.xsh",
        \\pure fallback(value, backup) { value ?? backup }
        \\let failure: Result[Int, Str] = Err("bad")
        \\print "must not run"
        \\let rejected = fallback(failure, "bad")
        \\
    , .run);
    try testing.expect(invalid == .rejected);
    try testing.expectEqualStrings("zxsh.unsupported", invalid.rejected.diagnostics[0].code);
}

test "inferred addition checks each application before execution" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure combine(left, right) { left + right }
        \\pure relay(left, right) { combine(left, right) }
        \\assert combine(40, 2) == 42
        \\assert combine(1.0, 2.0) == 3.0
        \\assert combine("one", " two") == "one two"
        \\assert combine(1s, 2s) == 3s
        \\assert combine([1], [2]) == [1, 2]
        \\assert relay("a", "b") == "ab"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    for ([_][]const u8{
        "pure combine(a, b) { a + b }\nprint \"must not run\"\nlet invalid = combine(1, true)\n",
        "pure combine(a, b) { a + b }\nlet invalid = combine(true, false)\n",
        "pure combine(a, b) { a + b }\nlet invalid = combine(1, 2.0)\n",
    }) |source| {
        const result = try zxsh.prepare(arena, "bad-add.xsh", source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqualStrings("check.operator-type", result.rejected.diagnostics[0].code);
    }
    const unsigned = try zxsh.prepare(arena, "unsigned-add.xsh", "pure combine(a, b) { a + b }\nlet a: UInt = 2\nlet value = combine(a, a)\n", .run);
    try testing.expect(unsigned == .program);
}

test "inferred local stores preserve the collection item contract" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure largest(items) { var best = items[0]; for item in items { if item > best { best = item } }; best }
        \\pure last_negated(items) { var kept = items[0]; for item in items { kept = -item }; kept }
        \\assert largest([1, 5, 2]) == 5
        \\assert largest(["a", "c", "b"]) == "c"
        \\assert last_negated([1, 2]) == -2
        \\assert last_negated([1.5, 2.5]) == -2.5
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    for ([_][]const u8{
        "pure last(items) { var kept = items[0]; for item in items { kept = -item }; kept }\nprint \"must not run\"\nlet result = last([true])\n",
        "pure largest(items) { var best = items[0]; for item in items { if item > best { best = item } }; best }\nprint \"must not run\"\nlet result = largest([true])\n",
    }) |source| {
        const result = try zxsh.prepare(arena, "bad-store.xsh", source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqualStrings("check.operator-type", result.rejected.diagnostics[0].code);
    }
    const separate = try zxsh.prepare(arena, "separate.xsh", "pure bad(items, values) { var kept = items[0]; for item in values { kept = item }; kept }\nlet result = bad([1], [\"x\"])\n", .run);
    try testing.expect(separate == .rejected);
    try testing.expectEqualStrings("zxsh.unsupported", separate.rejected.diagnostics[0].code);
}

test "inferred stream callbacks run lazily and retain effect bounds" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\proc apply(transform, value) { transform(value) }
        \\stream each(transform, value) { yield apply(transform, value) }
        \\proc observe(value: Str) [io, error] -> Result[Str] { print "callback"; Ok(value) }
        \\let source = each(value: "demo", transform: observe)
        \\print "before"
        \\let values = source |> collect()
        \\assert values == [Ok("demo")]
        \\print "after"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("before\ncallback\nafter\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const cases = [_]struct { source: []const u8, code: []const u8 }{
        .{
            .source = "proc apply(f, v) { f(v) }\nstream each(f, v) { yield apply(f, v) }\nproc observe(v: Int) [io, error] -> Result[Int] { print \"callback\"; Ok(v) }\nproc forbidden() [error] { let values = each(observe, 2) |> collect(); let _ = values }\nprint \"must not run\"\nforbidden()\n",
            .code = "check.effect-violation",
        },
        .{
            .source = "proc apply(f, v) { f(v) }\nstream each(f, v) { yield apply(f, v) }\npure increment(v: Int) -> Int { v + 1 }\nprint \"must not run\"\nlet values = each(increment, \"bad\") |> collect()\n",
            .code = "check.callable-mismatch",
        },
    };
    for (cases) |case| {
        const result = try zxsh.prepare(arena, "bad-stream-callback.xsh", case.source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqualStrings(case.code, result.rejected.diagnostics[0].code);
    }
}

test "inferred guarded fields retain optionality per application" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure name(value) { value?.name }
        \\pure fields(value) { {a: value?.name, b: value?.count} }
        \\pure relay(value) { fields(value) }
        \\type Text = {name: Str}
        \\type Number = {name: Int}
        \\type Maybe = {name: Str?}
        \\type Both = {name: Str, count: Int}
        \\let text: Text? = {name: "demo"}
        \\let number: Number? = {name: 7}
        \\let missing: Text? = null
        \\let nested: Maybe? = {name: null}
        \\let both: Both? = {name: "demo", count: 3}
        \\let a: Str? = name(text)
        \\let b: Int? = name(number)
        \\let c: Str? = name(missing)
        \\let d: Str? = name(nested)
        \\assert a == "demo"
        \\assert b == 7
        \\assert c == null
        \\assert d == null
        \\let pair = relay(both)
        \\assert pair.a == "demo"
        \\assert pair.b == 3
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    for ([_][]const u8{
        "pure name(value) { value?.name }\nprint \"must not run\"\nlet result = name(3)\n",
        "pure name(value) { value?.name }\ntype Row = {other: Str}\nlet row: Row? = {other: \"x\"}\nprint \"must not run\"\nlet result = name(row)\n",
    }) |source| {
        const result = try zxsh.prepare(arena, "bad-guarded-field.xsh", source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqualStrings("check.null-safe-field", result.rejected.diagnostics[0].code);
    }
}

test "inferred guarded Result fields preserve failures and reject a second optional hop" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\type Row = {name: Str}
        \\pure name(value) -> Result[Str, Str] { Ok(value?.name) }
        \\let source: Result[Row, Str] = Ok({name: "demo"})
        \\let failure: Result[Row, Str] = Err("kept")
        \\let expected_success: Result[Str, Str] = Ok("demo")
        \\let expected_failure: Result[Str, Str] = Err("kept")
        \\assert name(source) == expected_success
        \\assert name(failure) == expected_failure
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const invalid = try zxsh.prepare(arena, "bad-result-field.xsh",
        \\type Row = {name: Str}
        \\pure name(value) -> Result[Str, Str] { Ok(value?.name) }
        \\let source: Result[Row?, Str] = Ok(null)
        \\print "must not run"
        \\let rejected = name(source)
        \\
    , .run);
    try testing.expect(invalid == .rejected);
    try testing.expectEqualStrings("check.null-safe-field", invalid.rejected.diagnostics[0].code);
}

test "inferred stream loops instantiate their iterable item domain" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\stream above(items, floor) { for item in items { if item > floor { yield item } } }
        \\let numbers = above([1, 5, 3], 2) |> collect()
        \\let words = above(["a", "c", "b"], "a") |> collect()
        \\let octets = above(b"\x01\x05\x03", 2) |> collect()
        \\assert numbers == [5, 3]
        \\assert words == ["c", "b"]
        \\assert octets == [5, 3]
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const invalid = try zxsh.prepare(arena, "bad-stream-loop.xsh",
        \\stream above(items, floor) { for item in items { if item > floor { yield item } } }
        \\print "must not run"
        \\let values = above([true], false) |> collect()
        \\
    , .run);
    try testing.expect(invalid == .rejected);
    try testing.expectEqualStrings("check.operator-type", invalid.rejected.diagnostics[0].code);
}

const CancelFileIo = struct {
    stage: enum { open, read, create, stat, timestamps },

    fn open(userdata: ?*anyopaque, _: std.Io.Dir, _: []const u8, _: std.Io.Dir.OpenFileOptions) std.Io.File.OpenError!std.Io.File {
        const self: *CancelFileIo = @ptrCast(@alignCast(userdata.?));
        if (self.stage == .open) return error.Canceled;
        return .{ .handle = 0, .flags = .{ .nonblocking = false } };
    }

    fn create(userdata: ?*anyopaque, _: std.Io.Dir, _: []const u8, _: std.Io.Dir.CreateFileOptions) std.Io.File.OpenError!std.Io.File {
        const self: *CancelFileIo = @ptrCast(@alignCast(userdata.?));
        if (self.stage == .create) return error.Canceled;
        return .{ .handle = 0, .flags = .{ .nonblocking = false } };
    }

    fn stat(userdata: ?*anyopaque, _: std.Io.Dir, _: []const u8, _: std.Io.Dir.StatFileOptions) std.Io.Dir.StatFileError!std.Io.File.Stat {
        const self: *CancelFileIo = @ptrCast(@alignCast(userdata.?));
        if (self.stage == .stat) return error.Canceled;
        return std.mem.zeroes(std.Io.File.Stat);
    }

    fn timestamps(_: ?*anyopaque, _: std.Io.Dir, _: []const u8, _: std.Io.Dir.SetTimestampsOptions) std.Io.Dir.SetTimestampsError!void {
        return error.Canceled;
    }

    fn read(_: ?*anyopaque, _: std.Io.Operation) std.Io.Cancelable!std.Io.Operation.Result {
        return error.Canceled;
    }

    fn readPositional(_: ?*anyopaque, _: std.Io.File, _: []const []u8, _: u64) std.Io.File.ReadPositionalError!usize {
        return error.Canceled;
    }

    fn close(_: ?*anyopaque, _: []const std.Io.File) void {}
};

test "filesystem adapters preserve host cancellation" {
    var vtable = std.Io.failing.vtable.*;
    vtable.dirOpenFile = CancelFileIo.open;
    vtable.dirCreateFile = CancelFileIo.create;
    vtable.dirStatFile = CancelFileIo.stat;
    vtable.dirSetTimestamps = CancelFileIo.timestamps;
    vtable.fileClose = CancelFileIo.close;
    vtable.fileReadPositional = CancelFileIo.readPositional;
    vtable.operate = CancelFileIo.read;
    const cases = [_]struct { source: []const u8, stage: @FieldType(CancelFileIo, "stage") }{
        .{ .stage = .open, .source = "let r = p\"missing\".lines()\nassert r is Err(_)\n" },
        .{ .stage = .open, .source = "let r = p\"missing\".bytes_lines()\nassert r is Err(_)\n" },
        .{ .stage = .open, .source = "let r = p\"missing\".read_lines()\nassert r is Err(_)\n" },
        .{ .stage = .read, .source = "for line in p\"missing\".lines()? { print $line }\n" },
        .{ .stage = .read, .source = "let r = p\"missing\".read_lines()\nassert r is Err(_)\n" },
        .{ .stage = .create, .source = "let r = p\"target\".touch_from(p\"reference\")\nassert r is Err(_)\n" },
        .{ .stage = .stat, .source = "let r = p\"target\".touch_from(p\"reference\")\nassert r is Err(_)\n" },
        .{ .stage = .timestamps, .source = "let r = p\"target\".touch_from(p\"reference\")\nassert r is Err(_)\n" },
    };
    for (cases) |case| {
        var fake: CancelFileIo = .{ .stage = case.stage };
        const io: std.Io = .{ .userdata = &fake, .vtable = &vtable };
        var state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer state.deinit();
        const arena = state.allocator();
        const program = try zxsh.prepare(arena, "cancel.xsh", case.source, .run);
        try testing.expect(program == .program);
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        var stats: zxsh.eval.Stats = .{};
        try testing.expectError(error.Canceled, zxsh.eval.run(arena, .{
            .gpa = testing.allocator,
            .io = io,
            .out = &out.writer,
            .err = &err.writer,
            .executable = "zxsh",
            .args = &.{},
            .env = &empty_env,
            .source = program.program.source,
            .stats = &stats,
        }, program.program.ir));
        try testing.expectEqualStrings("", out.written());
        try testing.expectEqualStrings("", err.written());
        try testing.expectEqual(@as(u64, 0), stats.live_bytes);
    }
}

test {
    _ = @import("archive_list.zig");
    _ = @import("host_bytes.zig");
    _ = @import("archive_create.zig");
    _ = @import("archive_extract.zig");
    _ = @import("cli_main.zig");
    _ = @import("handler_format.zig");
    _ = @import("handler_tools.zig");
    _ = @import("sqlite_adapter.zig");
    _ = @import("host_dns.zig");
    _ = @import("host_ssh.zig");
    _ = @import("ssh_exec.zig");
    _ = @import("test_mock.zig");
    _ = @import("test_linux_fake.zig");
    _ = @import("net_job.zig");
    _ = @import("net_transport.zig");
    _ = @import("host_scalar.zig");
    _ = @import("base_encoding.zig");
    _ = @import("test_cli_timeout.zig");
    _ = @import("test_select.zig");
    _ = @import("compression.zig");
}

test "CLI stdout discards broken pipes but preserves other write failures" {
    var buffer: [8]u8 = undefined;
    var file = std.Io.File.Writer.initStreaming(.stdout(), .failing, &buffer);
    file.mode = .failure;
    file.err = error.BrokenPipe;
    var out: @import("cli_stdout.zig") = .{ .file = &file };
    try out.interface.writeAll("hello");
    try out.interface.flush();
    try out.interface.writeAll("after");
    try out.interface.flush();
    try testing.expect(out.broken);

    file.interface.end = 0;
    var direct: @import("cli_stdout.zig") = .{ .file = &file };
    try direct.interface.writeAll("longer than the buffer");
    try testing.expect(direct.broken);

    file.interface.end = 0;
    file.err = error.AccessDenied;
    var failed: @import("cli_stdout.zig") = .{ .file = &file };
    try failed.interface.writeAll("hello");
    try testing.expectError(error.WriteFailed, failed.interface.flush());
    try testing.expect(!failed.broken);
    file.interface.end = 0;
    try testing.expectError(error.WriteFailed, failed.interface.writeAll("longer than the buffer"));
}

test "checked stderr flush reports an absent descriptor only when output is pending" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const script = try zxsh.prepare(arena, "t.xsh",
        \\io.flush_stderr()?
        \\io.write_stderr("pending")?
        \\if let Err(failure) = io.flush_stderr() {
        \\  assert failure.errno == 9
        \\} else { assert false }
        \\io.flush_stderr()?
        \\
    , .run);
    try testing.expect(script == .program);
    const program = script.program;
    var env: std.process.Environ.Map = .init(arena);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err_buffer: [256]u8 = undefined;
    var err: std.Io.Writer = .fixed(&err_buffer);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err,
        .stderr_file = .stderr(),
        .stderr_closed = true,
        .executable = "zxsh",
        .args = &.{},
        .env = &env,
        .source = program.source,
    }, program.ir);
    try testing.expectEqualStrings("", err.buffered());
    try testing.expectEqual(@as(u8, 0), status);
}

const sample =
    \\pure add(a: Int, b: Int) -> Int {
    \\  return a + b
    \\}
    \\proc greet(name: Str) {
    \\  print "hi" $name
    \\}
    \\var total = 0
    \\while total < 3 {
    \\  total += 1
    \\}
    \\assert add(total, 1) == 4, "sum"
    \\greet("x")
    \\for arg in args {
    \\  print $arg
    \\}
    \\
;

test "parametric records reject invalid declarations and applications" {
    const cases = [_][]const u8{
        "type Box[T, T] = {value: T}\n",
        "type Box[Int] = {value: Int}\n",
        "type Box[T] = {value: Missing}\n",
        "type Box[T] = {value: Box[List[T]]}\n",
        "type Box[T] = {value: T, value: T}\n",
        "type Box[T] = {value: T}\ntype Bad = Box\n",
        "type Box[T] = {value: T}\ntype Bad = Box[Int, Str]\n",
        "type Box[T] = {value: T = 1}\n",
        "type Marker[T] = {name: Str}\nlet value = Marker(name: \"unsolved\")\n",
    };
    for (cases) |source| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| try testing.expect(result.diagnostics.len != 0),
        }
    }
}

fn prepared(arena: std.mem.Allocator, text: []const u8) !ir.Program {
    return switch (try zxsh.prepare(arena, "t.xsh", text, .run)) {
        .program => |p| p.ir,
        .rejected => |r| {
            for (r.diagnostics) |d| std.debug.print("unexpected diagnostic {s}: {s}\n", .{ d.code, d.message });
            return error.TestUnexpectedResult;
        },
    };
}

test "target typed error payload variants bind positional and named fields" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\error Failure = Bad(code: Int)
        \\pure positional() -> Failure { .Bad(7) }
        \\pure named() -> Failure { .Bad(code: 8) }
        \\pure through_err() -> Result[Int, Failure] { Err(.Bad(code: 9)) }
    ;
    _ = try prepared(arena, source);

    const invalid_sources = .{
        .{ .text = "error Failure = Bad(code: Int)\npure bad() -> Failure { .Bad() }\n", .code = "check.error-constructor" },
        .{ .text = "error Failure = Bad(code: Int)\npure bad() -> Failure { .Bad(code: \"x\") }\n", .code = "check.type-mismatch" },
        .{ .text = "error Failure = Bad(code: Int)\npure bad() { .Bad(1) }\n", .code = "check.inferred-variant" },
    };
    inline for (invalid_sources) |case| {
        switch (try zxsh.prepare(arena, "invalid.xsh", case.text, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                try testing.expect(result.diagnostics.len != 0);
                try testing.expectEqualStrings(case.code, result.diagnostics[0].code);
            },
        }
    }
}

test "optional typed Results support null tests" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\error Failure = Bad(code: Int)
        \\pure optional() -> Result[Int, Failure]? { null }
        \\pure is_null() -> Bool { optional() == null }
    ;
    _ = try prepared(arena, source);

    const invalid = "error Failure = Bad(code: Int)\npure optional() -> Result[Int, Failure]? { null }\npure bad() -> Bool { optional() == 1 }\n";
    switch (try zxsh.prepare(arena, "invalid.xsh", invalid, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expect(result.diagnostics.len != 0);
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
        },
    }
}

test "payload constructor proc calls invalidate loop narrowing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\var value: Str? = "ready"
        \\let absent = value == null
        \\proc mutate() [] -> Int { value = null; 1 }
        \\error Failure = Bad(code: Int)
        \\for item in [1] {
        \\  let failure: Failure = .Bad(mutate())
        \\}
        \\if !absent { let checked: Str = value }
    ;
    switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expect(result.diagnostics.len != 0);
            try testing.expectEqualStrings("check.type-mismatch", result.diagnostics[0].code);
        },
    }
}

test "guard failure parameters expose Result errors only in the failure branch" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\error ParseError = Empty
        \\pure parse(text: Str) -> Result[Int, ParseError] { return Err(.Empty("bad input")) when text == ""; Ok(text.byte_len()) }
        \\pure read(text: Str) -> Result[Int, ParseError] {
        \\  guard let size = parse(text) else { |failure|
        \\    return Err(failure)
        \\  }
        \\  Ok(size)
        \\}
    ;
    _ = try prepared(arena, source);

    const invalid =
        \\pure read(value: Str?) -> Int {
        \\  guard let text = value else { |failure|
        \\    return 0
        \\  }
        \\  text.byte_len()
        \\}
    ;
    switch (try zxsh.prepare(arena, "invalid.xsh", invalid, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expect(result.diagnostics.len != 0);
            try testing.expectEqualStrings("check.block-params", result.diagnostics[0].code);
        },
    }
}

test "keyword type names and invalid fallback headers have distinct diagnostics" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectFirstCode(arena, "type match = {value: Int}\n", "parse.expected-ident");
    try expectFirstCode(arena, "let mixed = {null: 1, true}\n", "parse.set-literal");
    try expectFirstCode(arena, "let value = Ok(1) ?? { |a, b| 2 }\n", "check.fallback-block-params");
    switch (try zxsh.prepare(arena, "ordinary.xsh", "let value = { |failure| 2 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 2), r.diagnostics.len);
            try testing.expectEqualStrings("check.fallback-block-context", r.diagnostics[0].code);
            try testing.expectEqualStrings("check.block-params", r.diagnostics[1].code);
        },
    }
    switch (try zxsh.prepare(arena, "fallback.xsh", "let value = Ok(1) ?? { || 2 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 2), r.diagnostics.len);
            try testing.expectEqualStrings("parse.block-params", r.diagnostics[0].code);
            try testing.expectEqualStrings("parse.fallback-block-params", r.diagnostics[1].code);
        },
    }
}

test "main can use a default list but cannot bind one script argument to it" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const required = "proc main(argv: List[Str]) { print argv.len() }\n";
    const defaulted = "proc main(argv: List[Str] = [\"default\"]) { print argv.len() }\n";
    try expectFirstCode(arena, required, "compact.main-missing-spread");
    try expectFirstCode(arena, required ++ "main(@args)\n", "compact.main-missing-spread");
    for ([_][]const u8{ defaulted, defaulted ++ "main(@args)\n" }) |source| {
        const ran = try runCounted(arena, source, &.{});
        try testing.expectEqual(@as(u8, 0), ran.status);
        try testing.expectEqualStrings("1\n", ran.stdout);
    }
    const explicit = try runCounted(arena, required ++ "main(args)\n", &.{});
    try testing.expectEqualStrings("0\n", explicit.stdout);
    try expectFirstCode(arena, "proc main(x: List[Str] = [], y: Str) { print x.len() }\n", "check.default-param");

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "entry.xsh", .data = defaulted });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const supplied = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "entry.xsh", "--", "arg" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 3 }, supplied.term);
    try testing.expect(std.mem.indexOf(u8, supplied.stderr, "runtime.compact-unsupported-main") != null);
}

test "path display fixes respect argument quoting, text boundaries and explicit padding" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const prefix =
        \\proc show(marker: Path) {
        \\  let label = marker.display()
        \\  let wide = fp"abc/{marker.display():>8}/x"
        \\  print $label $wide
        \\  run echo f"abc{marker.display():>5}"
        \\
    ;
    const original = prefix ++
        \\  let path = fp"a/{marker.display()}/b"
        \\  run printf "%s" $path "--flag=${marker.display()}" "${marker.display()}" ${marker.display()}
        \\}
        \\
        \\show(p"m")
        \\
    ;
    const fixed = prefix ++
        \\  let path = fp"a/{marker}/b"
        \\  run printf "%s" $path "--flag=${marker}"
    ;
    for ([_]bool{ true, false }) |only| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "entry.xsh", .data = original });
        const result = try std.process.run(arena, testing.io, .{
            .argv = if (only) &.{ tool, "lint", "--only", "lint.redundant-path-display", "--fix", "entry.xsh" } else &.{ tool, "lint", "--fix", "entry.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
        const actual = try tmp.dir.readFileAlloc(testing.io, "entry.xsh", arena, .limited(4096));
        const suffix = "\n}\n\nshow(p\"m\")\n";
        try testing.expectEqualStrings(if (only) fixed ++ " \"${marker}\" ${marker}" ++ suffix else fixed ++ " $marker $marker" ++ suffix, actual);
    }
}

test "lint selects a keyword field without its needless annotation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const row = "let row = {type: \"file\", in: 2} # keep\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "row.xsh", .data = row ++ "let label: Str = row.get(\"type\")?\nprint $label\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.needless-annotation,lint.prefer-known-field-access", "--fix", "row.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    const fixed = try tmp.dir.readFileAlloc(testing.io, "row.xsh", arena, .limited(4096));
    try testing.expectEqualStrings(row ++ "let label = row.type\nprint $label\n", fixed);
}

test "verified module exports retain callable signatures" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\##! A module.
        \\let prefix = "prefix"
        \\pure private(value: Str) -> Str { value }
        \\## A public value.
        \\export let visible = 1
        \\## A public function.
        \\export pure label(value: Str = "default") -> Str { private(value) }
        \\
    ;
    const loaded = try zxsh.loader.alone(arena, "module.xsh", text);
    var program = switch (try zxsh.prepareLoaded(arena, loaded, .{ .module = .text })) {
        .program => |p| p.ir,
        .rejected => return error.TestUnexpectedResult,
    };
    try testing.expectEqual(@as(usize, 2), program.exports.len);
    const exported = program.exports[1];
    try testing.expectEqualStrings("label", exported.name);
    try testing.expectEqualStrings("value", exported.parameter_names[0]);
    try testing.expect(exported.parameter_defaults[0]);
    try testing.expectEqual(ir.Type.str, program.functions[exported.function.?].ret);
    const corrupt = try arena.dupe(ir.ModuleExport, program.exports);
    corrupt[1].function = @intCast(program.functions.len);
    program.exports = corrupt;
    try testing.expect((try verify.verify(arena, program)) == .failed);
}

test "a dynamic module exports a function alias under the alias name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\##! A module.
        \\pure render(value: Str, prefix: Str = "label:") -> Str { prefix + value }
        \\let base = 3
        \\## A public alias.
        \\export let format = render
        \\
    ;
    const loaded = try zxsh.loader.alone(arena, "module.xsh", text);
    var program = switch (try zxsh.prepareLoaded(arena, loaded, .{ .module = .text })) {
        .program => |p| p.ir,
        .rejected => return error.TestUnexpectedResult,
    };
    try testing.expectEqual(@as(usize, 1), program.exports.len);
    const exported = program.exports[0];
    try testing.expectEqualStrings("format", exported.name);
    try testing.expect(exported.kind == .callable);
    try testing.expectEqualStrings("prefix", exported.parameter_names[1]);
    try testing.expect(exported.parameter_defaults[1]);
    const corrupt = try arena.dupe(ir.ModuleExport, program.exports);
    corrupt[0].function = @intCast(program.functions.len);
    program.exports = corrupt;
    try testing.expect((try verify.verify(arena, program)) == .failed);
    const copied = try zxsh.loader.alone(arena, "module.xsh",
        \\##! A module.
        \\let base = 3
        \\## A public copy.
        \\export let copy = base
        \\
    );
    switch (try zxsh.prepareLoaded(arena, copied, .{ .module = .text })) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code),
    }
}

test "loaded procedures require checked effects and cannot run in a forged pure caller" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const contract =
        \\type Api = module { export proc write(root: Path) [fs, error] -> Result[Path, Error] }
        \\let api = module.load(p"implementation.xsh")?.require(Api)?
        \\
    ;
    try expectFirstCode(arena, contract ++ "pure run_it(root: Path) -> Result[Path, Error] { api.write(root) }\n", "check.pure-effect");
    var program = try prepared(arena, contract ++ "proc run_it(root: Path) [fs, error] -> Result[Path, Error] { api.write(root) }\n");
    const functions = try arena.dupe(ir.Function, program.functions);
    program.functions = functions;
    for (functions) |*function| {
        if (function.kind != .proc) continue;
        function.kind = .pure;
        try expectRejected(arena, program, "pure function calls a module proc");
        function.kind = .proc;
        function.callable_effects = 0;
        try expectRejected(arena, program, "module proc exceeds caller effects");
        break;
    } else return error.TestUnexpectedResult;

    const loaded = try zxsh.loader.alone(arena, "implementation.xsh",
        \\##! A proc.
        \\## Returns its path.
        \\export proc write(root: Path) [fs, error] -> Result[Path, Error] { root }
    );
    var implementation = switch (try zxsh.prepareLoaded(arena, loaded, .{ .module = .text })) {
        .program => |p| p.ir,
        .rejected => return error.TestUnexpectedResult,
    };
    const exports = try arena.dupe(ir.ModuleExport, implementation.exports);
    implementation.exports = exports;
    exports[0].effects = 0;
    try expectRejected(arena, implementation, "module export effects do not match function");
}

test "a signature inspected by require cannot transport unsupported arguments" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var program = try prepared(arena,
        \\type Plugin = module {
        \\  export pure first(xs: Any) -> Int
        \\  export pure second(xs: List[Any]) -> Int
        \\}
        \\let plugin = module.load(p"plugin.xsh")?.require(Plugin)?
        \\print plugin.first([1])
    );
    const contracts = try arena.dupe(ir.ModuleContract, program.module_contracts);
    const methods = try arena.dupe(ir.ModuleMethod, contracts[0].methods);
    methods[0].params = methods[1].params;
    contracts[0].methods = methods;
    program.module_contracts = contracts;
    try expectRejected(arena, program, "bad module call parameter");
}

test "verified module callable cannot invoke a different method" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\type Plugin = module {
        \\  export pure first() -> Str
        \\  export pure second() -> Str
        \\}
        \\let plugin = module.load(p"plugin.xsh")?.require(Plugin)?
        \\let chosen = plugin.get("first")?
        \\print chosen()
        \\
    ;
    var program = try prepared(arena, text);
    const invocation = for (program.code) |instruction| {
        if (instruction.op == .module_call) break instruction;
    } else return error.TestUnexpectedResult;
    const corrupt = try arena.dupe(u32, program.extra);
    const method_operand = invocation.c + 2;
    corrupt[method_operand] = if (corrupt[method_operand] == 0) 1 else 0;
    program.extra = corrupt;
    switch (try verify.verify(arena, program)) {
        .ok => return error.TestUnexpectedResult,
        .failed => |failure| try testing.expectEqualStrings("bad module callable target", failure.reason),
    }
}

test "verified Any requirement cannot synthesize a nested module callable" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const callable: ir.Type = @enumFromInt(hand_types.len);
    const record: ir.Type = @enumFromInt(hand_types.len + 1);
    var program = try entryProgram(arena, &.{ .int, .any, record }, &.{
        .{ .op = .const_int, .a = 0, .b = 0 },
        .{ .op = .copy, .a = 1, .b = 0 },
        .{ .op = .any_require, .a = 2, .b = 1, .span = 0 },
        .{ .op = .halt, .a = ir.none },
    }, &.{1});
    const extra_types = [_]ir.types.Desc{
        .{ .module_callable = .{ .contract = 0, .index = 0 } },
        .{ .record = &.{.{ .name = "callback", .ty = callable }} },
    };
    program.types = &(hand_types ++ extra_types);
    program.module_contracts = &.{.{
        .exact = false,
        .methods = &.{.{
            .name = "render", .kind = .pure, .ret = .str, .effects = null,
            .params = &.{}, .parameter_names = &.{}, .parameter_defaults = &.{}, .parameter_rest = &.{},
        }},
    }};
    program.spans = &.{ .{ .start = 0, .end = 1 }, .{ .start = 0, .end = 1 } };
    switch (try verify.verify(arena, program)) {
        .ok => return error.TestUnexpectedResult,
        .failed => |failure| try testing.expectEqualStrings("bad Any requirement", failure.reason),
    }
}

test "dynamic module initializers only admit literal nested loads and checked projections" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const accepted =
        \\##! Outer module.
        \\type Inner = module { export let version: Int }
        \\## Loads the version.
        \\export let version = module.load(p"inner.xsh")?.require(Inner)?.version
    ;
    const loaded = try zxsh.loader.alone(arena, "outer.xsh", accepted);
    try testing.expect(try zxsh.prepareLoaded(arena, loaded, .{ .module = .text }) == .program);
    for ([_]struct { source: []const u8, code: []const u8 }{
        .{ .source = "on SIGINT [] {\n}\n", .code = "check.signal-hook-module" },
        .{ .source = "let nested = module.load(path_fn())?\n", .code = "zxsh.unsupported" },
        .{ .source = "let nested = module.load(p\"inner.xsh\")?.require(Api)?.run()\n", .code = "zxsh.unsupported" },
    }) |case| {
        const invalid = try zxsh.loader.alone(arena, "outer.xsh", case.source);
        switch (try zxsh.prepareLoaded(arena, invalid, .{ .module = .text })) {
            .program => return error.TestUnexpectedResult,
            .rejected => |rejected| try testing.expectEqualStrings(case.code, rejected.diagnostics[0].code),
        }
    }
}

test "dynamic module preparation rejects mutable top level" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const loaded = try zxsh.loader.alone(arena, "module.xsh", "var count = 0\n");
    switch (try zxsh.prepareLoaded(arena, loaded, .{ .module = .text })) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| try testing.expectEqualStrings("check.module-top-level", rejected.diagnostics[0].code),
    }
}

test "module declaration checks distinguish entry docs and explicit standard aliases" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { source: []const u8, code: []const u8 }{
        .{ .source = "use json as json\n", .code = "check.standard-module-alias" },
        .{ .source = "type fs = Str\n", .code = "check.standard-module-shadow" },
        .{ .source = "##! Module.\nexport const name = \"x\"\n", .code = "check.missing-public-doc" },
        .{ .source = "##! Module.\n##! More module docs.\n\n## A name.\nexport const name = \"x\"\n\n##! Duplicate.", .code = "check.duplicate-module-doc" },
    };
    for (cases) |case| switch (try zxsh.prepare(arena, "module.xsh", case.source, .check)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| {
            for (rejected.diagnostics) |finding| {
                if (std.mem.eql(u8, finding.code, case.code)) break;
            } else return error.TestUnexpectedResult;
        },
    };
    switch (try zxsh.prepare(arena, "script.xsh", "use json\n", .check)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    }
}

test "direct module propagation in cleanup is refused" {
    const cases = [_][]const u8{
        "type A = module { export pure f(value: Str) -> Str }\nproc p() [fs, error] { defer { let m = module.load(p\"x.xsh\")?.require(A)? } }\np()\n",
    };
    for (cases) |source| {
        var state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer state.deinit();
        switch (try zxsh.prepare(state.allocator(), "test.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                const refused = for (result.diagnostics) |diagnostic| {
                    if (std.mem.eql(u8, diagnostic.code, "zxsh.unsupported")) break true;
                } else false;
                try testing.expect(refused);
            },
        }
    }
}

test "recovery collections refuse effectful callbacks before execution" {
    const source =
        \\proc mark(value: Int) [io] -> Int { print ${value}; value }
        \\let result: Result[List[Int]] = try { [mark(item) for item in [1, 2]] }
        \\let _ = result
    ;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    switch (try zxsh.prepare(state.allocator(), "test.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, result.diagnostics[0].message, "a proc call in a try block") != null);
        },
    }
}

test "a proc whose failure is inferred as a Result is accepted in a typed try block" {
    const source =
        \\error LocalError = Bad(message: Str)
        \\let data: Result[Int, LocalError] = Ok(3)
        \\proc helper() { let _ = "x".parse_int()? }
        \\let result = try {
        \\  helper()
        \\  data?
        \\}
        \\let _ = result
    ;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    switch (try zxsh.prepare(state.allocator(), "test.xsh", source, .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    }
}

const Mutable = struct {
    functions: []ir.Function,
    code: []ir.Inst,
    slot_types: []ir.Type,
    global_types: []ir.Type,
    extra: []u32,
    assertions: []ir.Assertion,
    base: ir.Program,

    fn init(arena: std.mem.Allocator, p: ir.Program) !Mutable {
        return .{
            .functions = try arena.dupe(ir.Function, p.functions),
            .code = try arena.dupe(ir.Inst, p.code),
            .slot_types = try arena.dupe(ir.Type, p.slot_types),
            .global_types = try arena.dupe(ir.Type, p.global_types),
            .extra = try arena.dupe(u32, p.extra),
            .assertions = try arena.dupe(ir.Assertion, p.assertions),
            .base = p,
        };
    }

    fn program(self: Mutable) ir.Program {
        var p = self.base;
        p.functions = self.functions;
        p.code = self.code;
        p.slot_types = self.slot_types;
        p.global_types = self.global_types;
        p.extra = self.extra;
        p.assertions = self.assertions;
        return p;
    }

    /// The absolute index of the first instruction with `op` in function `f`.
    fn find(self: Mutable, f: u32, op: ir.Op) usize {
        const range = self.functions[f].code;
        for (self.code[range.start..range.end()], range.start..) |inst, i| {
            if (inst.op == op) return i;
        }
        @panic("instruction not found");
    }
};

fn expectRejected(arena: std.mem.Allocator, p: ir.Program, reason: []const u8) !void {
    switch (try verify.verify(arena, p)) {
        .ok => {
            std.debug.print("verifier accepted a program that should fail with: {s}\n", .{reason});
            return error.TestUnexpectedResult;
        },
        .failed => |f| {
            if (std.mem.indexOf(u8, f.reason, reason) == null) {
                std.debug.print("expected reason containing '{s}', got '{s}'\n", .{ reason, f.reason });
                return error.TestUnexpectedResult;
            }
        },
    }
}

test "Pure handle entry points retain their checked signatures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena,
        \\pure offset(value: Int = 7) -> Int { value + 1 }
        \\proc effectful() -> Int { print "effect"; 8 }
        \\pure choose(callback = offset) -> Pure { callback }
        \\let handle = choose()
        \\print ${handle.call().require(Int)?}
        \\
    );
    var mutated = try Mutable.init(arena, p);
    const construct = mutated.find(0, .const_pure_handle);
    const target = p.code[construct].b;
    const proc_index = for (p.functions, 0..) |function, i| {
        if (function.kind == .proc) break @as(u32, @intCast(i));
    } else return error.TestUnexpectedResult;
    mutated.code[construct].b = proc_index;
    try expectRejected(arena, mutated.program(), "bad Pure handle");

    mutated.code[construct].b = target;
    const entries = p.functions[target].call_entrypoints.?;
    mutated.extra[entries.start] = proc_index;
    try expectRejected(arena, mutated.program(), "bad Pure entry signature");
}

test "the verifier checks a prepared Pure default's diagnostic span mode" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena,
        \\pure bounded(count: UInt = -1) -> Int { count }
        \\let handle: Pure = bounded
        \\print ${handle.call().require(Int)?}
        \\
    );
    var mutated = try Mutable.init(arena, p);
    const check = for (mutated.code) |*instruction| {
        if (instruction.op == .require_uint and instruction.d == ir.constraint_caller_span) break instruction;
    } else return error.TestUnexpectedResult;
    check.d = 1;
    try expectRejected(arena, mutated.program(), "bad unsigned argument span");
}

test "map lookup constrains a local list item before its first append" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const body =
        \\proc lookup() -> Int {
        \\  var items = []
        \\  loop {
        \\    if items.len() > 0 {
        \\      let first = items[0]
        \\      return (CODES.get(items[0]) ?? 0) + (CODES.get(first) ?? 0)
        \\    }
        \\
    ;
    const suffix = "  }\n}\nprint (lookup())\n";
    const strings = "const CODES: Map[Int] = {x: 5}\n";
    const integers = "const CODES: Map[Int, Int] = {[1]: 5}\n";
    for ([_][]const u8{
        strings ++ body ++ "    items += [\"x\"]\n" ++ suffix,
        integers ++ body ++ "    items += [1]\n" ++ suffix,
    }) |source| {
        const ran = try runCounted(arena, source, &.{});
        try testing.expectEqual(@as(u8, 0), ran.status);
        try testing.expectEqualStrings("10\n", ran.stdout);
    }

    const conflict = strings ++ body ++ "    items += [7]\n" ++ suffix;
    switch (try zxsh.prepare(arena, "conflict.xsh", conflict, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expect(!r.hasUnsupported());
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
            try testing.expectEqualStrings("7", r.source.slice(r.diagnostics[0].span));
        },
    }
}

test "membership resolves at each application and validates unsigned keys first" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure has(item, container) { item in container }
        \\pure ordered(container) {
        \\  var visits = 0
        \\  var key = 1
        \\  key -= 2
        \\  let result: Result[Bool] = try { key in container }
        \\  match result { Ok(_) => visits; Err(_) => visits + 1 }
        \\}
        \\let unsigned: Map[UInt, Int] = {[0]: 7}
        \\let signed: Map[Int, Int] = {[0]: 3}
        \\print ${has("b", ["a", "b"])} ${has(0, unsigned)} ${has(-1, [1])}
        \\print ${ordered(unsigned)} ${ordered(signed)}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("true true false\n1 0\n", ran.stdout);
    try expectFirstCode(state.allocator(), "pure has(item, container) { item in container }\nlet v = has(true, [1])\n", "check.operator-type");
    try expectFirstCode(state.allocator(), "pure has(item, container) { item in container }\nlet v = has(\"k\", 7)\n", "check.membership-type");
}

test "a mismatched needle against a known container names the argument that supplied it" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const sources = [_]struct { text: []const u8, argument: []const u8 }{
        .{ .text = "pure known(items, names: List[Str]) {\n  for item in items { if item in names { return true } }\n  false\n}\nlet v = known([1], [\"a\"])\n", .argument = "[1]" },
        .{ .text = "pure known(item, names: List[Str]) { item in names }\nlet v = known(1, [\"a\"])\n", .argument = "1" },
    };
    for (sources) |source| switch (try zxsh.prepare(state.allocator(), "t.xsh", source.text, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
            try testing.expectEqualStrings(source.argument, source.text[r.diagnostics[0].span.start..r.diagnostics[0].span.end]);
        },
    };
    try expectRefusedSource(state.allocator(), "pure known(record, names: List[Str]) { record.k in names }\nlet v = known({k: 1}, [\"a\"])\n");
}

test "the verifier requires a lexical recovery for a recoverable unsigned key" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena,
        \\pure held(container: Map[UInt, Int], key: Int) -> Bool { key in container }
        \\let unsigned: Map[UInt, Int] = {[0]: 7}
        \\print ${held(unsigned, 0)}
        \\
    );
    var mutated = try Mutable.init(arena, p);
    const validation = for (mutated.code) |*instruction| {
        if (instruction.op == .require_uint_schema) break instruction;
    } else return error.TestUnexpectedResult;
    validation.c = 2;
    try expectRejected(arena, mutated.program(), "bad");
}

test "annotated empty collections reach a generic length" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure measure(items) { items.len() }
        \\let counts: Map[Str, Int] = map.empty()
        \\let names: Set[Str] = set.empty()
        \\print ${measure(counts)} ${measure(names)} ${measure(set.from(["a"]))}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("0 0 1\n", ran.stdout);
    try expectFirstCode(state.allocator(), "pure measure(items) { items.len() }\nlet v = measure(1)\n", "check.callable-mismatch");
}

test "try blocks carry structured success values" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Entry = {name: Str, values: Map[Str, Int]}
        \\type Scale = pure(n: Int) -> Int
        \\type Holder = {callback: Scale}
        \\pure double(n: Int) -> Int { n * 2 }
        \\let entry = try { Entry(name: "a", values: {a: 1}) }
        \\let name = match entry { Ok(value) => value.name, Err(_) => "bad" }
        \\let holder = Holder(callback: double)
        \\let scaled = try { holder.callback }
        \\let amount = match scaled { Ok(scale) => scale(3), Err(_) => 0 }
        \\let empty = try { null }
        \\let absent = match empty { Ok(value) => value == null, Err(_) => false }
        \\print ${name} ${amount} ${absent}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("a 6 true\n", ran.stdout);
}

test "returning a propagated error constructor uses the declared return context" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error InvalidObservation = QueueStatus
        \\type Obj = {a: Int}
        \\proc f(flag: Bool) [error] -> Obj {
        \\  if flag { return Err(InvalidObservation.QueueStatus("bad"))? }
        \\  Obj(a: 1)
        \\}
        \\let ok = f(false)
        \\let bad = try { f(true) }
        \\let label = match bad { Ok(_) => "unexpected", Err(InvalidObservation.QueueStatus {message}) => message, else => "other" }
        \\print ${ok.a} ${label}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("1 bad\n", ran.stdout);
}

test "block expressions in a try block assign in source order" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure ordered(container) {
        \\  var visits = 0
        \\  let result = try {
        \\    let key = { visits += 1; -1 }
        \\    key in { visits += 10; container }
        \\  }
        \\  match result { Ok(_) => visits; Err(_) => visits + 100 }
        \\}
        \\let signed: Map[Int, Int] = {[0]: 3}
        \\let unsigned: Map[UInt, Int] = {[0]: 7}
        \\print ${ordered(unsigned)} ${ordered(signed)}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("101 11\n", ran.stdout);
}

test "an operand is read before a right side that assigns its variable" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc main() {
        \\  var spelled = 1
        \\  spelled = spelled + (if true {
        \\    spelled = 10
        \\    5
        \\  } else {
        \\    0
        \\  })
        \\  var a = 1
        \\  let b = a * (if true {
        \\    a = 10
        \\    3
        \\  } else {
        \\    0
        \\  })
        \\  var s = "a"
        \\  s = s + (if true {
        \\    s = "z"
        \\    "b"
        \\  } else {
        \\    ""
        \\  })
        \\  var pushed = ["old"]
        \\  pushed = pushed.push(if true {
        \\    pushed = ["new"]
        \\    "added"
        \\  } else {
        \\    ""
        \\  })
        \\  print "${spelled} ${b} ${a} ${s} ${pushed.len()} ${pushed[0]}"
        \\}
        \\main()
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("6 3 10 ab 2 old\n", ran.stdout);
}

test "a Unit environment scope tail propagates a Result Unit expression" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc check_tail(ok: Bool) [error] -> Result[Unit] {
        \\  assert ok, "tail failure"
        \\}
        \\proc scoped(ok: Bool) [env, error] -> Result[Unit] {
        \\  env ({ZXSH_SCOPE_TEST: "inside"}) { check_tail(ok) }?
        \\}
        \\scoped(true)?
        \\assert scoped(false) is Err(_)
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "a map stage can call a qualified module function" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let items = ["scratch", "other"] |> map(bytes.from_text) |> collect()
        \\assert items == [b"scratch", b"other"]
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "a fallback can supply a pipeline input" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let lines = b"a\nb".utf8() ?? "" |> split("\n")
        \\assert lines == ["a", "b"]
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "a conditional proc tail completes a Unit environment scope" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc check_tail(ok: Bool) [error] -> Result[Unit, Error] {
        \\  assert ok, "tail failure"
        \\}
        \\proc scoped(flag: Str?, ok: Bool) [env, error] -> Result[Unit, Error] {
        \\  if let value = flag {
        \\    env ({ZXSH_SCOPE_TEST: value}) { check_tail(ok) }
        \\  } else {
        \\    check_tail(ok)
        \\  }
        \\}
        \\scoped("inside", true)?
        \\assert scoped("inside", false) is Err(_)
        \\assert scoped(null, false) is Err(_)
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "a for loop visits each element of a Set once" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let unique: Set[Str] = set.from(["b", "a", "b"])
        \\var items: List[Str] = []
        \\for item in unique { items += [item] }
        \\assert items == ["a", "b"]
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "env PATH scopes nest and restore on every exit" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc show(tag: Str) [env, error, io] { print $tag ${env.get("PATH")?} }
        \\proc leave() [env, error, io] -> Result[Unit] {
        \\  env ({PATH: "/outer"}) {
        \\    defer show("outer-defer")
        \\    env ({PATH: [p"/c", p"/d"]}) {
        \\      defer show("inner-defer")
        \\      return
        \\    }
        \\  }
        \\}
        \\env ({PATH: "/base"}) {
        \\  leave()?
        \\  show("restored")
        \\  for i in [1, 2, 3] {
        \\    env ({PATH: f"/loop{i}"}) {
        \\      continue when i == 1
        \\      show("loop")
        \\      break
        \\    }?
        \\  }
        \\  let failed: Result[Unit] = try {
        \\    env ({PATH: "/fail"}) {
        \\      assert false, "boom"
        \\    }?
        \\  }
        \\  match failed { Ok(_) => print "ok"; Err(error) => print $error.message }
        \\  show("after")
        \\}?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("inner-defer /c:/d\nouter-defer /outer\nrestored /base\nloop /loop2\nassertion failed: false: boom\nafter /base\n", ran.stdout);
}

test "an invalid env PATH value fails before the scope body" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const caught = try runCounted(state.allocator(),
        \\proc enter() {
        \\  env ({PATH: [p"/a", p"/b:c"]}) {
        \\    print "body"
        \\  }
        \\}
        \\match enter() { Ok(_) => print "ok"; Err(error) => print $error.message }
        \\env ({PATH: "x\u{0}y"}) {
        \\  print "body"
        \\}?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), caught.status);
    try testing.expectEqualStrings("environment path list entry 1 contains the separator `:`\n", caught.stdout);
    try testing.expect(std.mem.indexOf(u8, caught.stderr, "nul-argv: argv items cannot contain NUL bytes") != null);
    for ([_][]const u8{
        "env ({PATH: [1]}) {\n}?\n",
        "env ({PATH: []}) {\n}?\n",
        "env ({PATH: null}) {\n}?\n",
    }) |source| try expectFirstCode(state.allocator(), source, "check.env-value");
    try expectFirstCode(state.allocator(), "proc f() [error] {\n  env ({PATH: \"/a\"}) {\n  }\n}\n", "check.effect-violation");
    try expectFirstCode(state.allocator(), "pure f() -> Result[Unit] {\n  env ({PATH: \"/a\"}) {\n  }\n}\n", "check.pure-effect");
    const scope_tail = try zxsh.prepare(state.allocator(), "scope-tail.xsh", "proc f() -> Int {\n  env ({PATH: \"/a\"}) {\n  }\n}\n", .run);
    switch (scope_tail) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            const diagnostic = r.diagnostics[0];
            try testing.expectEqualStrings("check.type-mismatch", diagnostic.code);
            try testing.expectEqualStrings("expected Int, found Result[Unit, Error]", diagnostic.label);
            const position = r.source.position(diagnostic.span.start);
            try testing.expectEqual(2, position.line);
            try testing.expectEqual(3, position.column);
        },
    }
    const captured = try runCounted(state.allocator(),
        \\let r: Result[Unit] = env ({PATH: [p"/b:c"]}) {
        \\}
        \\match r { Ok(_) => print "ok"; Err(error) => print $error.message }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), captured.status);
    try testing.expectEqualStrings("environment path list entry 0 contains the separator `:`\n", captured.stdout);
}

test "a child process sees the scoped PATH" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test child { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let out = fp"{dir}/out"
        \\  env ({PATH: "/scoped:/bin"}) {
        \\    let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "printf %s \"$PATH\""], dir, {}, b"", out, fp"{dir}/err")
        \\    assert process.run(plan)?.exit_code()? == 0
        \\  }?
        \\  assert out.read_text()? == "/scoped:/bin"
        \\  assert env.get("PATH") is Err(_)
        \\}
        \\
    , root, .fromSeconds(5));
    try testing.expectEqual(@as(usize, 1), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
}

test "a test body binds a stream producer whose effects run when it is pulled" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\stream delayed_file_marker(marker: Path) [fs, error] -> Stream[Int] {
        \\  marker.write("pulled")
        \\  yield 7
        \\}
        \\test producer_runs_when_pulled { |ctx|
        \\  let marker = test.temp_path(ctx, name: "marker")
        \\  let rows = delayed_file_marker(marker)
        \\  assert ! marker.exists()?
        \\  var values = []
        \\  without fs {
        \\    values = rows |> collect()
        \\  }
        \\  assert values == [7]
        \\  assert marker.read_text()? == "pulled"
        \\}
        \\
    , root, .zero);
    try testing.expectEqual(@as(usize, 1), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
}

test "module handles retain their verified contract" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena,
        \\type A = module { export pure f(value: Str) -> Str }
        \\let left = module.load(p"a.xsh")?.require(A)?
        \\let right = module.load(p"b.xsh")?.require(A)?
        \\print ${left.f("x")}
        \\
    );
    var mutated = try Mutable.init(arena, p);
    const call = mutated.find(0, .module_call);
    const operands = mutated.code[call].c;
    mutated.extra[operands + 1] = 1;
    try expectRejected(arena, mutated.program(), "module call contract");

    const require_index = mutated.find(0, .module_check);
    mutated.extra[operands + 1] = p.extra[operands + 1];
    mutated.code[require_index].c = 1;
    try expectRejected(arena, mutated.program(), "bad module check contract");

    var container = p;
    const descs = try arena.alloc(ir.types.Desc, p.types.len + 1);
    @memcpy(descs[0..p.types.len], p.types);
    const require = p.code[require_index];
    const result = p.slot_types[p.functions[0].slots.start + require.a];
    const handle = p.types[@intFromEnum(result)].result;
    descs[p.types.len] = .{ .list = handle };
    container.types = descs;
    try expectRejected(arena, container, "list of an invalid item type");
}

test "a lowered program verifies" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, sample);
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, p));
}

test "the verifier checks clock result and purity" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena, "proc clock() [time] -> Int { let s = \"text\"; time.now() }\nprint ${clock()}\n");
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(1, .time_now)].a = m.code[m.find(1, .const_str)].a;
        try expectRejected(arena, m.program(), "bad time_now");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[1].kind = .pure;
        try expectRejected(arena, m.program(), "a pure function reads the clock");
    }
}

test "the verifier rejects an invalid string iteration index" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "for character in \"éx\" { print $character }\n");
    var mutated = try Mutable.init(arena, program);
    const instruction = mutated.find(0, .str_scalar_at);
    mutated.code[instruction].c = mutated.code[instruction].b;
    try expectRejected(arena, mutated.program(), "bad string iteration");
}

test "the verifier rejects invalid enum pattern tests" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "enum Choice { First, Second }\nlet n = 1\nmatch First { First => print \"first\"\n Second => print \"second\" }\nprint $n\n");
    {
        var mutated = try Mutable.init(arena, program);
        const instruction = mutated.find(0, .enum_is);
        mutated.code[instruction].c = 2;
        try expectRejected(arena, mutated.program(), "bad enum test");
    }
    {
        var mutated = try Mutable.init(arena, program);
        const instruction = mutated.find(0, .enum_is);
        mutated.code[instruction].b = mutated.code[mutated.find(0, .const_int)].a;
        // The first enum constant may precede the integer literal.
        for (mutated.code) |inst| if (inst.op == .const_int and mutated.slot_types[inst.a] == .int) {
            mutated.code[instruction].b = inst.a;
            break;
        };
        try expectRejected(arena, mutated.program(), "bad enum test");
    }
}

test "the verifier rejects invalid enum payload projections" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "enum Choice { Empty, Item(Str) }\nmatch Item(\"x\") { Item(\"x\") => print \"yes\"\n else => print \"no\" }\n");
    var mutated = try Mutable.init(arena, program);
    mutated.code[mutated.find(0, .enum_field)].d = 1;
    try expectRejected(arena, mutated.program(), "bad enum field");
}

test "the verifier requires a source span for unmatched statement matches" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "match 3 { 1 => print \"one\"\n 2 => print \"two\" }\n");
    var mutated = try Mutable.init(arena, program);
    mutated.code[mutated.find(0, .match_no_arm)].span = ir.none;
    try expectRejected(arena, mutated.program(), "a fallible instruction has no span");
}


test "the verifier rejects an invalid map comprehension source" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "let n = 1\nlet result = {x: x for x in [n]}\n");
    var mutated = try Mutable.init(arena, program);
    mutated.code[mutated.find(0, .map_collect)].b = mutated.code[mutated.find(0, .const_int)].a;
    try expectRejected(arena, mutated.program(), "bad map comprehension");
}

test "string iteration refuses an index inside a Unicode scalar" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "let offset = 1\nprint $offset\nfor character in \"é\" { print $character }\n");
    var mutated = try Mutable.init(arena, program);
    const instruction = mutated.find(0, .str_scalar_at);
    mutated.code[instruction].c = mutated.code[mutated.find(0, .const_int)].a;
    mutated.base.spans = &.{.{ .start = 0, .end = 1 }};
    for (mutated.code) |*inst| inst.span = 0;
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, mutated.program()));
    const status, _ = try execute(arena, mutated.program());
    try testing.expectEqual(@as(u8, 3), status);
}

test "the verifier rejects a non-string record membership key" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let row = {a: 1}\nlet present = \"a\" in row\nlet n = 2\n");
    var m = try Mutable.init(arena, p);
    m.code[m.find(0, .contains)].b = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "contains of a non-Str key in a Record");
}

test "unused stream declarations do not occupy executable function slots" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const program = try prepared(arena, "stream unused() [] -> Stream[Int] { yield 1 }\npure value() -> Int { 42 }\nassert value() == 42\n");
    try testing.expectEqual(@as(usize, 2), program.functions.len);
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, program));
    const bound = try prepared(arena, "stream rows() [] -> Stream[Int] { yield 1 }\nprint \"before\"\nlet source = rows()\n");
    try testing.expectEqual(@as(usize, 2), bound.functions.len);
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, bound));
    switch (try zxsh.prepare(arena, "t.xsh", "stream bad() [] -> Stream[Int] { yield @1 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| try testing.expectEqualStrings("check.yield-delegation", rejected.diagnostics[0].code),
    }
}

test "the verifier checks erased record reads" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "pure read(row: Record, key: Str) -> Any { row[key] }\nlet value = read({a: 1}, \"a\")\n");
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(1, .record_read);
        m.code[at].b = m.code[at].a;
        try expectRejected(arena, m.program(), "bad record_read");
    }
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(1, .record_read);
        m.code[at].c = m.code[at].b;
        try expectRejected(arena, m.program(), "bad record_read");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(1, .record_read)].span = ir.none;
        try expectRejected(arena, m.program(), "fallible instruction has no span");
    }
}

test "generic display refuses non-displayable instances" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "proc show(value) [io] { print $value }\nproc forward(value) [io, error] { show(value)? }\nforward([1, 2])?\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| try testing.expectEqualStrings("check.type-mismatch", rejected.diagnostics[0].code),
    }
}

test "generic formatted display refuses non-displayable instances" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "pure label(value) { f\"{value}\" }\nlet shown = label([1, 2])\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| try testing.expectEqualStrings("check.type-mismatch", rejected.diagnostics[0].code),
    }
}

test "the verifier checks replacement operands and their initialization" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let result = \"abc\".replace(\"a\", with: \"b\")\nlet number = 1\n");
    {
        var m = try Mutable.init(arena, p);
        const replacement = m.find(0, .str_replace);
        m.code[replacement].c = @intCast(m.extra.len);
        try expectRejected(arena, m.program(), "bad string replacement operands");
    }
    {
        var m = try Mutable.init(arena, p);
        const replacement = m.find(0, .str_replace);
        m.extra[m.code[replacement].c + 1] = m.code[m.find(0, .const_int)].a;
        try expectRejected(arena, m.program(), "bad string replacement");
    }
    {
        var m = try Mutable.init(arena, p);
        const replacement = m.find(0, .str_replace);
        m.extra[m.code[replacement].c + 2] = m.code[replacement].a;
        try expectRejected(arena, m.program(), "read before it is written");
    }
}

test "the verifier rejects uppercase on a non-string slot" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let result = \"abc\".upper()\nlet number = 1\n");
    var m = try Mutable.init(arena, p);
    m.code[m.find(0, .str_upper)].b = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "bad string uppercase");
}

test "the verifier requires a string-list destination for regex captures" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let groups = rx\"(a)?(b)\".captures(\"b\")\nlet invalid = [1]\n");
    var m = try Mutable.init(arena, p);
    m.code[m.find(0, .regex_captures)].a = m.code[m.find(0, .list_new)].a;
    try expectRejected(arena, m.program(), "bad regex captures");
}

test "Int bitset methods widen UInt modes and masks without truncation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\let mode: UInt? = 0o100755
        \\let missing: UInt? = null
        \\let entries = [{path: "a", mode: mode}, {path: "b", mode: missing}]
        \\assert ((entries |> where .path == "a")[0].mode ?? 0).bit_and(0o777) == 0o755
        \\let mask: UInt = 4611686018427387904
        \\let top: UInt = 9223372036854775807
        \\let bits: Int = (entries[1].mode ?? 0).bit_or(mask: mask)
        \\assert bits == mask
        \\assert top.clear_bits(mask) == 4611686018427387903
        \\assert bits.bit_and(top) == mask
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);

    const negative = try runCounted(arena, "let mode: UInt = 1\nlet value = mode.bit_and(-1)\n", &.{});
    try testing.expect(negative.status != 0);
    try testing.expect(std.mem.indexOf(u8, negative.stderr, "integer-bitset") != null);
}

test "UInt in the function body excludes signed scalar bitset evaluation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const signed = try runCounted(arena,
        \\pure bits(a: Int, b: Int) -> Int { a.bit_or(b) }
        \\let n: UInt = 0
        \\assert bits(n, -1) == -1
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), signed.status);

    for ([_][]const u8{
        "pure bits(a: UInt, b: Int) -> Int { a.bit_or(b) }\nlet result = bits(0, -1)\n",
        "pure bits(a: Int, b: UInt) -> Int { a.bit_or(b) }\nlet result = bits(-1, 0)\n",
        "pure bits(a: Int) -> Int { let m: UInt = 0; a.bit_or(1) }\nlet result = bits(-1)\n",
        "pure bits(a: Int) -> UInt { a.bit_and(1) }\nlet result = bits(-1)\n",
        "pure bits(a: Int) -> Int { a.clear_bits(-1) }\nlet result = bits(0)\n",
        "proc bits(a: Int) -> Int { a.bit_or(1) }\nlet result = bits(-1)\n",
    }) |source| {
        const ran = try runCounted(arena, source, &.{});
        try testing.expectEqual(@as(u8, 3), ran.status);
        try testing.expect(std.mem.indexOf(u8, ran.stderr, "integer-bitset") != null);
    }
}

test "the verifier rejects an unknown Int bitset operation" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let value = 4.bit_or(1)\n");
    var m = try Mutable.init(arena, p);
    m.code[m.find(0, .int_bitset)].d = ir.none;
    try expectRejected(arena, m.program(), "bad bitset operands");
}

test "the verifier checks split operands and their initialization" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let result = \"a,b\".split(\",\", 1)\nlet later = \"future\"\n");
    {
        var m = try Mutable.init(arena, p);
        const split = m.find(0, .str_split);
        m.code[split].c = @intCast(m.extra.len);
        try expectRejected(arena, m.program(), "bad string split operands");
    }
    {
        var m = try Mutable.init(arena, p);
        const split = m.find(0, .str_split);
        m.extra[m.code[split].c + 2] = m.code[split].b;
        try expectRejected(arena, m.program(), "bad string split");
    }
    {
        var m = try Mutable.init(arena, p);
        const split = m.find(0, .str_split);
        const later = for (m.code[split + 1 ..]) |instruction| {
            if (instruction.op == .const_str) break instruction.a;
        } else return error.TestUnexpectedResult;
        m.extra[m.code[split].c + 1] = later;
        try expectRejected(arena, m.program(), "read before it is written");
    }
}

test "the verifier checks Str.find operand types and initialization" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let offset = \"abc\".find(\"a\")\nlet later = 1\n");
    {
        var m = try Mutable.init(arena, p);
        const find = m.find(0, .str_find);
        m.extra[m.code[find].c + 2] = m.code[find].b;
        try expectRejected(arena, m.program(), "bad string find operands");
    }
    {
        var m = try Mutable.init(arena, p);
        const find = m.find(0, .str_find);
        m.extra[m.code[find].c + 2] = m.code[m.find(0, .const_int)].a;
        try expectRejected(arena, m.program(), "read before it is written");
    }
}

test "Bytes.find accepts byte needles and uses byte offsets" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\let data = b"\xff\0\xfe\0"
        \\assert data.find(b"\0") == 1
        \\assert data.find(start: 2, needle: b"\0") == 3
        \\assert data.find(b"", 4) == 4
        \\assert data.find(b"", 5) == null
        \\assert data.find(b"\0", -1) == null
        \\assert bytes.from_text("é").find(b"\xa9") == 1
        \\
    , &.{});
    try testing.expectEqual(0, ran.status);
}

test "the verifier requires a function reference destination" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\pure apply(callback, value) { callback(value) }
        \\pure increment(value: Int) -> Int { value + 1 }
        \\let result = apply(increment, 1)
    );
    var m = try Mutable.init(arena, p);
    m.code[m.find(0, .const_function_ref)].a = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "bad function reference");
}

test "the verifier rejects lowercase on a non-string slot" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let result = \"ABC\".lower()\nlet number = 1\n");
    var m = try Mutable.init(arena, p);
    m.code[m.find(0, .str_lower)].b = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "bad string lowercase");
}

test "the verifier rejects a float constant with an invalid pool index or destination" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let value = 1.5\nlet number = 1\n");
    var bad_index = try Mutable.init(arena, p);
    bad_index.code[bad_index.find(0, .const_float)].b = @intCast(p.ints.len);
    try expectRejected(arena, bad_index.program(), "bad const_float");
    var bad_type = try Mutable.init(arena, p);
    const int_slot = bad_type.code[bad_type.find(0, .const_int)].a;
    bad_type.code[bad_type.find(0, .const_float)].a = int_slot;
    try expectRejected(arena, bad_type.program(), "bad const_float");
}

test "mutable NonEmpty values are refused at inferred calls" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "pure length(values) { values.len() }\nvar original: NonEmpty[Int] = [1]\nlet copy: NonEmpty[Int] = original\nlet _ = length(copy)\n";
    switch (try zxsh.prepare(arena, "test.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            const refused = for (result.diagnostics) |diagnostic| {
                if (std.mem.eql(u8, diagnostic.code, "zxsh.unsupported") and std.mem.indexOf(u8, diagnostic.message, "mutable NonEmpty value passed to an inferred callable") != null) break true;
            } else false;
            try testing.expect(refused);
        },
    }
}

test "the verifier rejects an empty NonEmpty list" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let values: NonEmpty[Int] = [1]\nlet empty: List[Int] = []\n");
    var m = try Mutable.init(arena, p);
    const f = m.functions[0];
    const view: ir.types.View = .{ .descs = p.types };
    var nonempty: ?usize = null;
    var empty: ?u32 = null;
    var empty_slot: ?u32 = null;
    for (m.code[f.code.start..f.code.end()], f.code.start..) |inst, at| {
        if (inst.op != .list_new) continue;
        const ty = p.slot_types[f.slots.start + inst.a];
        if (view.desc(ty) == .nonempty) nonempty = at else if (view.desc(ty) == .list) {
            empty = inst.b;
            empty_slot = inst.a;
        }
    }
    const constructor = nonempty orelse return error.TestUnexpectedResult;
    m.code[constructor].b = empty orelse return error.TestUnexpectedResult;
    try expectRejected(arena, m.program(), "an empty NonEmpty list");
    var tail = try Mutable.init(arena, p);
    tail.code[constructor].op = .list_tail;
    tail.code[constructor].b = tail.code[constructor].a;
    try expectRejected(arena, tail.program(), "an operation cannot establish a NonEmpty value");
    var concat = try Mutable.init(arena, p);
    concat.code[constructor].op = .list_concat;
    concat.code[constructor].b = empty_slot orelse return error.TestUnexpectedResult;
    concat.code[constructor].c = empty_slot orelse return error.TestUnexpectedResult;
    try expectRejected(arena, concat.program(), "bad list_concat");
}

test "the verifier checks map values and nonempty comprehension conversions" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const map = try prepared(arena, "let items: Map[Int] = {a: 1}\nlet values = items.values()\n");
    var bad_map = try Mutable.init(arena, map);
    const values = bad_map.find(0, .map_values);
    bad_map.code[values].b = bad_map.code[values].a;
    try expectRejected(arena, bad_map.program(), "bad map_values");

    const comprehension = try prepared(arena,
        "pure copy(items: NonEmpty[Int]) { [item for item in items] }\nlet items: NonEmpty[Int] = copy([1])\n");
    var bad_conversion = try Mutable.init(arena, comprehension);
    const conversion = for (bad_conversion.code, 0..) |inst, i| {
        if (inst.op == .list_nonempty) break i;
    } else return error.TestUnexpectedResult;
    bad_conversion.code[conversion].b = bad_conversion.code[conversion].a;
    try expectRejected(arena, bad_conversion.program(), "bad list_nonempty");
}

test "the verifier checks returned stream construction" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\error SourceFailure = Missing(message: Str) : NotFound
        \\stream input() -> Stream[Int] { yield 1 }
        \\proc source() -> Result[Stream[Int], SourceFailure] { Ok(input()) }
        \\proc copy(value) [error] { [value for item in source()] }
        \\let values = copy(1)
    );
    var m = try Mutable.init(arena, p);
    const constructor = for (m.code, 0..) |inst, i| {
        if (inst.op == .result_ok and inst.span != ir.none) break i;
    } else return error.TestUnexpectedResult;
    m.code[constructor].span = ir.none;
    try expectRejected(arena, m.program(), "bad result stream success");
}

test "the verifier confines fatal propagation to pure functions" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\pure collect_values(values: Result[List[Int]]) -> List[Int] { values |> collect }
        \\let ok: Result[List[Int]] = Ok([1])
        \\let items = collect_values(ok)
    );
    var m = try Mutable.init(arena, p);
    const function = for (m.functions, 0..) |f, i| {
        if (f.kind == .pure) break i;
    } else return error.TestUnexpectedResult;
    const unwrap = m.find(@intCast(function), .result_unwrap);
    try testing.expectEqual(ir.fatal_propagation, m.code[unwrap].d);
    try testing.expect((try verify.verify(arena, m.program())) == .ok);
    m.code[unwrap].d = ir.none;
    try expectRejected(arena, m.program(), "a pure function propagates without a Result");
    m.code[unwrap].d = ir.fatal_propagation;
    m.functions[function].kind = .proc;
    try expectRejected(arena, m.program(), "bad recovery control flow");
}

test "the verifier rejects a stream result constructed inside a try block" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\stream input() [] -> Stream[Int] { yield 1 }
        \\proc source() [error] -> Result[Stream[Int]] {
        \\  let caught: Result[Int] = try { let n = 1; n }
        \\  Ok(input())
        \\}
        \\for item in source() { print $item }
    );
    var m = try Mutable.init(arena, p);
    const constructor = for (m.code, 0..) |inst, i| {
        if (inst.op == .result_ok and inst.span != ir.none) break i;
    } else return error.TestUnexpectedResult;
    const function = for (m.functions, 0..) |f, i| {
        if (constructor >= f.code.start and constructor < f.code.end()) break i;
    } else return error.TestUnexpectedResult;
    const begin = m.find(@intCast(function), .recovery_begin);
    const end = m.find(@intCast(function), .recovery_end);
    const inside = for (begin + 1..end) |i| {
        if (m.code[i].op == .const_int) break i;
    } else return error.TestUnexpectedResult;
    try testing.expect((try verify.verify(arena, m.program())) == .ok);
    m.code[inside] = m.code[constructor];
    try expectRejected(arena, m.program(), "bad recovery control flow");
}

test "the verifier rejects a set operation with different input or output domains" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let incompatible: Set[Int] = set.empty()\nlet same = set.from([\"x\"])\nlet unioned = same | same\n");
    var m = try Mutable.init(arena, p);
    const other = m.code[m.find(0, .set_empty)].a;
    const union_at = m.find(0, .set_union);
    m.code[union_at].c = other;
    try expectRejected(arena, m.program(), "bad set operator domains");

    var result = try Mutable.init(arena, p);
    result.code[union_at].a = other;
    try expectRejected(arena, result.program(), "bad set operator domains");
}

test "the verifier rejects a non-Unit argument for a Unit parameter" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "proc source() {}\nproc accept(value = source()?) -> Unit { value }\nprint ${1}\naccept()\n");
    var m = try Mutable.init(arena, p);
    const entry = m.functions[0];
    const int_slot = m.code[m.find(0, .const_int)].a;
    const call = for (m.code[entry.code.start..entry.code.end()]) |inst| {
        if (inst.op != .call) continue;
        const callee = m.functions[inst.b];
        if (callee.params == 1 and p.slot_types[callee.slots.start] == .unit) break inst;
    } else return error.TestUnexpectedResult;
    m.extra[call.c + 1] = int_slot;
    try expectRejected(arena, m.program(), "call argument type does not match the parameter");
}

test "the verifier admits Unit data and rejects mistyped Unit operands" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\proc data(n: Int, u: Unit) {
        \\  let maybe: Unit? = u
        \\  let items = [u, u]
        \\  let same = u == u
        \\  print "${n} ${maybe == null} ${items.len()} ${same}"
        \\}
        \\pure some(n: Int) -> Unit? { unit() }
        \\pure ok(n: Int, u: Unit) -> Result[Unit] { Ok(u) }
        \\pure unit() -> Unit {}
        \\let held: Unit? = unit()
        \\proc show() { print "${held == null}" }
        \\data(1, unit())
        \\show()
        \\
    );
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, p));
    const optional_unit = for (p.types, 0..) |descriptor, i| {
        if (descriptor == .optional and descriptor.optional == .unit) break i;
    } else return error.TestUnexpectedResult;
    for (p.types) |descriptor| {
        if (descriptor == .list and descriptor.list == .unit) break;
    } else return error.TestUnexpectedResult;
    {
        const descs = try arena.dupe(ir.types.Desc, p.types);
        descs[optional_unit] = .{ .optional = .null };
        var m = p;
        m.types = descs;
        try expectRejected(arena, m, "an optional of an invalid type");
    }
    const named = struct {
        fn index(program: ir.Program, name: []const u8) !u32 {
            for (program.functions, 0..) |f, i| {
                if (std.mem.eql(u8, f.name, name)) return @intCast(i);
            }
            return error.TestUnexpectedResult;
        }
    };
    const data = try named.index(p, "data");
    const int_param: u32 = 0;
    const unit_param: u32 = 1;
    {
        var m = try Mutable.init(arena, p);
        const range = m.functions[data].code;
        const copy = for (m.code[range.start..range.end()], range.start..) |inst, i| {
            if (inst.op == .copy and inst.b == unit_param) break i;
        } else return error.TestUnexpectedResult;
        m.code[copy].b = int_param;
        try expectRejected(arena, m.program(), "copy between different types");
    }
    {
        var m = try Mutable.init(arena, p);
        const list = m.find(data, .list_new);
        m.extra[m.code[list].b + 2] = int_param;
        try expectRejected(arena, m.program(), "list_new item of the wrong type");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(data, .eq)].c = int_param;
        try expectRejected(arena, m.program(), "bad equality operands");
    }
    {
        var m = try Mutable.init(arena, p);
        const ok = try named.index(p, "ok");
        const success = m.find(ok, .result_ok);
        try testing.expectEqual(unit_param, m.code[success].b);
        m.code[success].b = int_param;
        try expectRejected(arena, m.program(), "bad result success");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(try named.index(p, "some"), .ret)].a = int_param;
        try expectRejected(arena, m.program(), "return value does not match the return type");
    }
    {
        var m = try Mutable.init(arena, p);
        const entry = m.functions[0];
        const store = for (m.code[entry.code.start..entry.code.end()], entry.code.start..) |inst, i| {
            if (inst.op == .store_global and p.slot_types[entry.slots.start + inst.b] == .unit) break i;
        } else return error.TestUnexpectedResult;
        m.code[store].b = m.code[m.find(0, .const_int)].a;
        try expectRejected(arena, m.program(), "bad store_global");
    }
}

test "the verifier rejects a list spread with incompatible items" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let xs = [1]\nlet ys = [\"x\"]\nlet joined = [@xs]\n");
    var m = try Mutable.init(arena, p);
    const f = m.functions[0];
    const view: ir.types.View = .{ .descs = p.types };
    const string_list = for (m.code[f.code.start..f.code.end()]) |inst| {
        if (inst.op != .list_new) continue;
        const ty = p.slot_types[f.slots.start + inst.a];
        if (view.isList(ty) and view.item(ty) == .str) break inst.a;
    } else return error.TestUnexpectedResult;
    m.code[m.find(0, .list_extend)].b = string_list;
    try expectRejected(arena, m.program(), "bad list_extend");
}

test "the verifier rejects a size constant outside the Int range" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let delay = 18446744073709551615ms\nlet size = 1KiB\n");
    var m = try Mutable.init(arena, p);
    const f = m.functions[0];
    var duration_index: ?u32 = null;
    var size_inst: ?usize = null;
    for (m.code[f.code.start..f.code.end()], f.code.start..) |inst, at| {
        if (inst.op != .const_unsigned) continue;
        const ty = p.slot_types[f.slots.start + inst.a];
        if (ty == .duration) duration_index = inst.b;
        if (ty == .uint) size_inst = at;
    }
    m.code[size_inst orelse return error.TestUnexpectedResult].b = duration_index orelse return error.TestUnexpectedResult;
    try expectRejected(arena, m.program(), "bad const_unsigned");
}

test "the verifier checks list slice operands and initialization" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let values = [1, 2]\nlet result = values[1..2]\n");
    {
        var m = try Mutable.init(arena, p);
        const slice = m.find(0, .slice);
        m.code[slice].c = m.code[slice].b;
        try expectRejected(arena, m.program(), "bad slice");
    }
    {
        var m = try Mutable.init(arena, p);
        const slice = m.find(0, .slice);
        m.code[slice].b = m.code[slice].a;
        try expectRejected(arena, m.program(), "read before it is written");
    }
    {
        var m = try Mutable.init(arena, p);
        const slice = m.find(0, .slice);
        m.code[slice].d = m.code[slice].b;
        try expectRejected(arena, m.program(), "bad slice");
    }
    {
        var m = try Mutable.init(arena, p);
        const slice = m.find(0, .slice);
        m.code[slice].d = m.code[slice].a;
        try expectRejected(arena, m.program(), "bad slice");
    }
}

test "the verifier checks text and byte slice operands" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{
        "let value = \"text\"\nlet result = value[1..]\n",
        "let value = b\"bytes\"\nlet result = value[1..]\n",
    }) |source| {
        const p = try prepared(arena, source);
        var m = try Mutable.init(arena, p);
        const slice = m.find(0, .slice);
        m.code[slice].b = m.code[slice].c;
        try expectRejected(arena, m.program(), "bad slice");
    }
}

test "the verifier checks byte slice and base64 operands" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let data = b\"abc\"\nlet part = data.slice(0, 1)\nlet text = data.base64()\n");
    {
        var m = try Mutable.init(arena, p);
        const slice = m.find(0, .bytes_slice);
        m.code[slice].c = m.code[slice].b;
        try expectRejected(arena, m.program(), "bad byte slice");
    }
    {
        var m = try Mutable.init(arena, p);
        const encoded = m.find(0, .bytes_base64);
        m.code[encoded].b = m.code[encoded].a;
        try expectRejected(arena, m.program(), "bad bytes base64");
    }
}

test "the verifier checks test error kind operands" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "test.error_kind(1, \"schema\")\n");
    {
        var m = try Mutable.init(arena, p);
        const instruction = m.find(0, .test_error_kind);
        m.code[instruction].c = m.code[instruction].b;
        try expectRejected(arena, m.program(), "bad test_error_kind");
    }
    {
        var m = try Mutable.init(arena, p);
        const instruction = m.find(0, .test_error_kind);
        m.code[instruction].d = m.code[instruction].b;
        try expectRejected(arena, m.program(), "bad test_error_kind");
    }
}

test "test comparisons require a typed assertion result and a string message" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena, "let result = test.eq(1, 2)\n");
    var wrong_result = try Mutable.init(arena, p);
    const comparison = wrong_result.find(0, .test_eq);
    wrong_result.code[comparison].a = wrong_result.code[comparison].b;
    try expectRejected(arena, wrong_result.program(), "bad test comparison");

    var wrong_message = try Mutable.init(arena, p);
    wrong_message.code[comparison].d = wrong_message.code[comparison].b;
    try expectRejected(arena, wrong_message.program(), "bad test comparison");
}

test "the verifier checks text and numeric adapter operands" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena,
        \\let fields = "a,b".fields(",")
        \\let wrapped = "abc".wrap(2)
        \\let reversed = "abc".reverse()
        \\let angle = 1.0.atan2(2.0)
        \\let formatted = 1.0.format_number("f")
        \\
    );
    {
        var changed = try Mutable.init(arena, program);
        const fields = changed.find(0, .str_fields);
        const wrap = changed.find(0, .str_wrap);
        changed.code[fields].c = changed.code[wrap].c;
        try expectRejected(arena, changed.program(), "bad fields delimiter");
    }
    {
        var changed = try Mutable.init(arena, program);
        const fields = changed.find(0, .str_fields);
        const wrap = changed.find(0, .str_wrap);
        changed.code[wrap].c = changed.code[fields].b;
        try expectRejected(arena, changed.program(), "bad wrap width");
    }
    {
        var changed = try Mutable.init(arena, program);
        changed.code[changed.find(0, .str_transform)].d = 99;
        try expectRejected(arena, changed.program(), "bad text transform");
    }
    {
        var changed = try Mutable.init(arena, program);
        const angle = changed.find(0, .float_atan2);
        changed.code[angle].c = changed.code[changed.find(0, .str_wrap)].c;
        try expectRejected(arena, changed.program(), "bad atan2 operands");
    }
    {
        var changed = try Mutable.init(arena, program);
        const format = changed.code[changed.find(0, .float_format_number)];
        changed.extra[format.c + 1] = format.b;
        try expectRejected(arena, changed.program(), "bad numeric format");
    }
}

test "the verifier rejects an invalid text conversion" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let text = try { b\"text\" as Str }\nlet number = 1\n");
    var m = try Mutable.init(arena, p);
    const conversion = m.find(0, .text_convert);
    m.code[conversion].b = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "bad text conversion");
    var recovery = try Mutable.init(arena, p);
    recovery.code[conversion].d = ir.none;
    try expectRejected(arena, recovery.program(), "bad recovery control flow");
}

test "the verifier restricts retry origin policy to retry recovery" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const retry = try prepared(arena, "let result = retry [] { 1 }\nlet _ = result\n");
    var invalid_retry = try Mutable.init(arena, retry);
    invalid_retry.code[invalid_retry.find(0, .recovery_begin)].d = 2;
    try expectRejected(arena, invalid_retry.program(), "bad recovery policy");
    const ordinary = try prepared(arena, "let result = try { 1 }\nlet _ = result\n");
    var invalid_ordinary = try Mutable.init(arena, ordinary);
    invalid_ordinary.code[invalid_ordinary.find(0, .recovery_begin)].d = 1;
    try expectRejected(arena, invalid_ordinary.program(), "bad recovery policy");
}

test "the verifier confines character counts to strings" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const program = try prepared(arena, "let text = \"é\"\nlet raw = b\"abc\"\nlet count = text.count_chars()\n");
    var mutated = try Mutable.init(arena, program);
    const count = mutated.find(0, .str_count_chars);
    const function = program.functions[0];
    const byte_slot = for (program.code[function.code.start..function.code.end()]) |inst| {
        if (inst.op == .const_str and program.slot_types[function.slots.start + inst.a] == .bytes) break inst.a;
    } else return error.TestUnexpectedResult;
    mutated.code[count].b = byte_slot;
    try expectRejected(arena, mutated.program(), "bad string count");
}

test "CRLF end positions exclude the carriage return" {
    var source = try zxsh.Source.init(testing.allocator, "test.xsh", "α\r\nnext\n");
    defer source.deinit(testing.allocator);
    const position = source.position(3);
    try testing.expectEqual(@as(u32, 1), position.line);
    try testing.expectEqual(@as(u32, 2), position.column);
}

test "dirname removes the last component without normalizing dots or path bytes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure directory(file) { file.dirname() }
        \\pure optional(file: Path?) -> Path? { file?.dirname() }
        \\let relative: RelPath = p"one/two"
        \\assert directory(relative) == p"one"
        \\assert optional(null) == null
        \\assert (optional(p"a/b") ?? p"missing") == p"a"
        \\let raw = b"a/\xff/file" as Path
        \\assert raw.dirname().bytes() == b"a/\xff"
        \\for file in [p"a/./b", p"leaf", p"/", p"trailing//leaf///", p"//server/foo", p"", p"a/.", p"////", p"//x", p"a/../f"] {
        \\  print (directory(file)) (file.parent())
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("a/. a\n. .\n/ /\ntrailing trailing\n//server //server\n. .\na .\n/ /\n/ /\na/.. a/..\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try expectDiagnostic(arena, "let r: RelPath = p\"a/b\"\nlet d: RelPath = r.dirname()\n", "check.type-mismatch");
    try expectDiagnostic(arena, "let d = p\"a\".dirname(1)\n", "check.arity");
    try expectDiagnostic(arena, "let d = p\"a\".dirname(value: 1)\n", "check.arity");
    try expectDiagnostic(arena, "let s = \"a\"\nlet d = s.dirname()\n", "check.unknown-method");

    const p = try prepared(arena, "let i = 1\nlet d = p\"a\".dirname()\n");
    var m = try Mutable.init(arena, p);
    const inst = m.find(0, .path_dirname);
    m.code[inst].b = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "bad path dirname");
}

test "path ext_or distinguishes hidden files, missing suffixes and trailing dots" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try zxsh.prepare(arena, "extensions.xsh",
        \\let fallback = "no" + "ne"
        \\assert p".profile".ext_or(fallback) == "none"
        \\assert p"plain".ext_or(fallback: fallback) == "none"
        \\assert p"file.".ext_or(fallback) == ""
        \\assert p"dir.ext/.name.tar.gz/".ext_or(fallback) == "gz"
        \\assert p"file.ext/.".ext_or(fallback) == "none"
        \\assert p"/".ext_or(fallback) == "none"
        \\assert (b"file.\xff" as Path).ext_or(fallback) == "�"
        \\let relative: RelPath = p"a.txt"
        \\assert relative.ext_or(fallback) == "txt"
        \\assert p"file.txt".with_ext("") == p"file"
    , .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    try expectFirstCode(arena, "let x = p\"file\".ext_or(3)\n", "check.type-mismatch");
    try expectFirstCode(arena, "let x = p\"file\".ext_or()\n", "check.arity");
    for ([_][]const u8{ "/", "a\\0b" }) |bad| {
        const source = try std.fmt.allocPrint(arena, "let _ = p\"file\".with_ext(\"{s}\")\n", .{bad});
        const ran = try runCounted(arena, source, &.{});
        try testing.expectEqual(@as(u8, 3), ran.status);
        try testing.expect(std.mem.indexOf(u8, ran.stderr, "err: path-extension: path extensions cannot contain '/' or NUL") != null);
    }
}

test "path padding counts display scalars and keeps the native bytes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try zxsh.prepare(arena, "path-pad.xsh",
        \\let raw = b"-\xc3\xa9\xe2\x82" as Path
        \\assert fp"{raw:>5}" == b"  -\xc3\xa9\xe2\x82" as Path
        \\assert fp"{raw:<5}" == b"-\xc3\xa9\xe2\x82  " as Path
        \\assert fp"""{raw:05}""" == b"-00\xc3\xa9\xe2\x82" as Path
        \\assert fp"{raw:>3}" == raw
        \\assert fp"{raw:<1}" == raw
        \\assert fp"x/{raw:<4}/{-7:04}" == b"x/-\xc3\xa9\xe2\x82 /-007" as Path
        \\assert f"{raw:>5}" == "  -é�"
        \\let relative: RelPath = p"a"
        \\assert fp"{relative:>3}" == p"  a"
    , .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    try expectFirstCode(arena, "let raw: RelPath = p\"a\"\nlet x: RelPath = fp\"{raw:>2}\"\n", "check.validated-literal");
    try expectFirstCode(arena, "let x = fp\"{1:<0}\"\n", "parse.fmt-spec");
    try expectFirstCode(arena, "let x = fp\"{1:>x}\"\n", "parse.fmt-spec");
    _ = try prepared(arena, "let x = fp\"{1:>1073741823}\"\n");
    try expectFirstCode(arena, "let x = fp\"{1:>1073741824}\"\n", "parse.fmt-spec");
    try expectFirstCode(arena, "let x = fp\"\"\"{2:>4294967296}\"\"\"\n", "parse.fmt-spec");
}

test "argv words retain native path fragments until explicitly displayed" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let raw = b"raw\xff" as Path
        \\let padded = fp"{raw:>6}"
        \\let native = run.bytes printf "%s" "--path=$padded"
        \\let shown = run.bytes printf "%s" "--path=${padded.display()}"
        \\assert native == b"--path=  raw\xff"
        \\assert shown == b"--path=  raw\xef\xbf\xbd"
    , &.{.{ "PATH", "/usr/bin:/bin" }});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "padding verifier checks the operand pair, width and alignment" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena, "let i = 1\nlet x = fp\"{p\"a\":>3}\"\n");
    var m = try Mutable.init(arena, p);
    const index = m.find(0, .str_pad);
    const pad = m.code[index];
    for ([_]ir.Type{ .str, .int, .rel_path }) |bad| {
        m.slot_types[m.functions[0].slots.start + pad.a] = bad;
        try expectRejected(arena, m.program(), "bad string padding");
    }
    m.slot_types[m.functions[0].slots.start + pad.a] = .path;
    m.slot_types[m.functions[0].slots.start + pad.b] = .str;
    try expectRejected(arena, m.program(), "bad string padding");
    m.slot_types[m.functions[0].slots.start + pad.b] = .path;
    m.code[index].b = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "bad string padding");
    m.code[index] = pad;
    m.code[index].d = 3;
    try expectRejected(arena, m.program(), "bad string padding");
    m.code[index] = pad;
    const widths = try arena.dupe(i64, p.ints);
    m.base.ints = widths;
    for ([_]i64{ -1, 0, 1073741824, std.math.maxInt(i64) }) |bad| {
        widths[pad.c] = bad;
        try expectRejected(arena, m.program(), "bad string padding");
    }
}

test "the verifier rejects a path interpolation with a non-string operand" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let value = 1\nlet target = fp\"{value}\"\n");
    var m = try Mutable.init(arena, p);
    const inst = m.find(0, .path_interpolate);
    const int = m.code[m.find(0, .const_int)].a;
    m.extra[m.code[inst].b + 1] = int;
    try expectRejected(arena, m.program(), "bad path interpolation operand");
}

test "the verifier requires initialized Int range bounds and a source span" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "for item in range(2, 4) { print $item }\n");
    var m = try Mutable.init(arena, p);
    const check_bounds = m.find(0, .range_bounds);
    const original = m.code[check_bounds];
    const condition = m.code[m.find(0, .lt)].a;
    m.code[check_bounds].b = condition;
    try expectRejected(arena, m.program(), "range bounds must be Int");
    m.code[check_bounds] = original;
    m.code[check_bounds].span = ir.none;
    try expectRejected(arena, m.program(), "a fallible instruction has no span");
    m.code[check_bounds] = original;
    const step = m.code[m.find(0, .neg)].a;
    m.code[check_bounds].c = step;
    try expectRejected(arena, m.program(), "read before it is written");
}

test "the verifier rejects a rest argument list of the wrong type" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let number = 1\nproc main(...argv: List[Str]) {}\n");
    var m = try Mutable.init(arena, p);
    const inst = m.find(0, .list_tail);
    m.code[inst].a = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "bad list_tail");
}

test "the verifier checks cli call operands" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let options = cli.parse([\"--jobs\", \"6\"], {jobs: {kind: \"Int\", default: 4}})?\n");
    {
        var m = try Mutable.init(arena, p);
        const instruction = m.find(0, .cli_call);
        m.code[instruction].c = 4;
        try expectRejected(arena, m.program(), "bad cli operation");
    }
    {
        var m = try Mutable.init(arena, p);
        const instruction = m.find(0, .cli_call);
        const arguments = m.code[instruction].b + 1;
        m.extra[arguments] = m.extra[arguments + 1];
        try expectRejected(arena, m.program(), "bad cli argv");
    }
    {
        var m = try Mutable.init(arena, p);
        const instruction = m.find(0, .cli_call);
        const arguments = m.code[instruction].b + 1;
        m.extra[arguments + 1] = m.extra[arguments];
        try expectRejected(arena, m.program(), "bad cli descriptor");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .cli_call)].c = 3;
        m.extra[m.code[m.find(0, .cli_call)].b + 3] = m.extra[m.code[m.find(0, .cli_call)].b + 1];
        try expectRejected(arena, m.program(), "bad cli command operands");
    }
}

test "cli descriptors reject malformed GNU configuration and unsupported path constraints" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][3][]const u8{
        .{ "let _ = cli.parse([], {gnu: {status: 256}})\n", "check.cli-descriptor", "`gnu` field `status` has an invalid Int value" },
        .{ "let _ = cli.parse([], {root: {kind: \"Path\", exists: true}})\n", "zxsh.unsupported", "cli path existence constraints" },
    }) |case| {
        switch (try zxsh.prepare(arena, "t.xsh", case[0], .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                try testing.expectEqualStrings(case[1], result.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, result.diagnostics[0].message, case[2]) != null);
            },
        }
    }
}

test "grouped CLI help caps padding without truncating long commands" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var stdout: std.Io.Writer.Allocating = .init(arena);
    var stderr: std.Io.Writer.Allocating = .init(arena);
    const entries: []const ir.CliEntry = &.{
        .{ .path = &.{"status"}, .params = .{ .start = 0, .len = 0 }, .description = "Show status.", .name = null, .help = null },
        .{ .path = &.{"rebuild_everything_from_source"}, .params = .{ .start = 0, .len = 0 }, .description = "Rebuild.", .name = null, .help = null },
    };
    const routed = try cli.route(arena, &.{}, entries, "", "tool.xsh", &.{"--help"}, &stdout.writer, &stderr.writer);
    try testing.expectEqual(@as(u8, 0), routed.status);
    try testing.expectEqualStrings("", stderr.written());
    try testing.expect(std.mem.indexOf(u8, stdout.written(),
        "  status                    Show status.\n  rebuild-everything-from-source  Rebuild.\n",
    ) != null);
}

test "a later cli command takes over an earlier alias" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\const commands = {a: {aliases: ["b"], positionals: ["one"]}, b: {positionals: ["two"]}}
        \\let parsed = cli.commands(["b", "x"], commands)?
        \\print ${parsed.command} ${parsed.action}
        \\
    , &.{});
    try testing.expectEqual(0, ran.status);
    try testing.expectEqualStrings("b b\n", ran.stdout);
}

test "a duplicate cli alias is reported at the whole descriptor" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const descriptor = "{a: {positionals: [\"one\"]}, b: {aliases: [\"a\"]}}";
    const source = "const commands = " ++ descriptor ++ "\nlet _ = cli.commands([], commands)\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            const diagnostic = result.diagnostics[0];
            try testing.expectEqualStrings("check.cli-descriptor", diagnostic.code);
            try testing.expectEqualStrings(descriptor, source[diagnostic.span.start..diagnostic.span.end]);
        },
    }
}

test "cli numeric and stop fields change nothing outside GNU mode" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\const schema = {lines: {form: "-n --lines N", kind: "Int", default: 1, numeric: true}, version: {form: "--version", default: false, stop: true}, files: {form: "...FILE"}}
        \\let parsed = cli.applet(["--version", "-n", "3", "-5"], schema)?
        \\print ${parsed.version} ${parsed.lines} ${parsed.files[0]}
        \\
    , &.{});
    try testing.expectEqual(0, ran.status);
    try testing.expectEqualStrings("true 3 -5\n", ran.stdout);
}

test "a dynamic GNU descriptor carries the configured usage status through propagation" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\pure dynamic(value: Record) -> Record { value }
        \\let _ = cli.parse(["-q"], dynamic({gnu: {prog: "demo", status: 125}}))?
        \\
    , &.{});
    try testing.expectEqual(125, ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expectEqualStrings("demo: invalid option -- 'q'\nTry 'demo --help' for more information.\n", ran.stderr);
}

test "GNU conflicts reset both the value and its source" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\const schema = {gnu: {}, brief: {form: "--brief", default: false, conflicts: ["verbose"]}, verbose: {form: "--verbose", default: false, conflicts: ["brief"]}}
        \\let parsed = cli.parse_full(["--brief", "--verbose"], schema)?
        \\assert !parsed.values.brief and parsed.values.verbose
        \\assert parsed.sources.get("brief")? == "default"
        \\assert parsed.sources.get("verbose")? == "argv"
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "cli calls release their records and failures on allocation failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "t.xsh",
        \\const schema = {tag: "List[Str]", name: {kind: "Str", default: "x"}}
        \\let full = cli.parse_full(["--tag", "a", "--tag", "b"], schema)?
        \\assert full.values.tag == ["a", "b"]
        \\let failed = cli.parse(["--nope"], schema)
        \\test.error_kind(failed, "cli-parse")
        \\let stopped = cli.applet(["-q"], {gnu: {}, quit: {form: "-q", default: false, stop: true}, text: {form: "TEXT"}})?
        \\assert stopped.quit
        \\test.error_kind(stopped.get("text"), "missing-field")?
        \\
    , .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "GNU conflicts restore empty lists for both repeated flags and options" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\const schema = {gnu: {}, tag: {form: "--tag", kind: "List[Str]"}, flag: {form: "--flag", kind: "List[Bool]", flag: true}, clear: {form: "--clear", default: false, conflicts: ["tag", "flag"]}}
        \\let reset = cli.parse_full(["--tag", "old", "--flag", "--clear"], schema)?
        \\assert reset.values.tag.len() == 0
        \\assert reset.values.flag.len() == 0
        \\assert reset.sources.get("tag")? == "absent"
        \\assert reset.sources.get("flag")? == "absent"
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "regex captures are released on reuse and allocation failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const allocator = state.allocator();
    const source =
        \\let re = rx"^(é)?(文)$"
        \\for text in ["é文", "文", "none"] {
        \\  let groups = re.captures(text)
        \\  if text == "none" { assert groups == [] }
        \\}
        \\
    ;
    const ran = try runCounted(allocator, source, &.{});
    try testing.expectEqual(0, ran.status);
    try testing.expectEqual(0, ran.stats.live_bytes);
    const program = try zxsh.prepare(allocator, "t.xsh", source, .run);
    try testing.expect(program == .program);
    var heap = test_heap.init();
    defer _ = heap.deinit();
    try testing.checkAllAllocationFailures(heap.allocator(), runUnderAllocator, .{ program, 0 });
}

test "alternating regex captures reuse compiled search storage" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var allocated: [2]u64 = undefined;
    for ([_]usize{ 1, 32 }, &allocated) |count, *bytes| {
        const ran = try runCounted(arena, try std.fmt.allocPrint(arena,
            \\for _ in range({d}) {{
            \\  assert rx"^([0-9]*)(.*)$".captures("12B") == ["12B", "12", "B"]
            \\  assert rx"^([A-Z]+)([0-9]+)$".captures("B12") == ["B12", "B", "12"]
            \\}}
            \\assert rx"^(a)$".captures("a") == ["a", "a"]
            \\
        , .{count}), &.{});
        try testing.expectEqualStrings("", ran.stderr);
        try testing.expectEqual(@as(u8, 0), ran.status);
        try testing.expectEqual(0, ran.stats.live_bytes);
        bytes.* = ran.stats.allocated_bytes;
    }
    try testing.expect(allocated[1] < 2 * allocated[0]);
}

test "interleaved regex find and captures retain bounded search storage" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var allocated: [2]u64 = undefined;
    for ([_]usize{ 1, 32 }, &allocated) |count, *bytes| {
        const ran = try runCounted(arena, try std.fmt.allocPrint(arena,
            \\for _ in range({d}) {{
            \\  assert rx"^<([0-9]+)>".captures("<13>") == ["<13>", "13"]
            \\  assert rx"^<([0-9]+)>".find("<13>")[0].end == 4
            \\  assert rx"^([A-Z][a-z]+) ".captures("flood: hello").is_empty()
            \\  assert rx"^([a-z]+):".captures("flood: hello")[1] == "flood"
            \\  assert rx"[\x00-\x1f]".find("a\nb\t").len() == 2
            \\}}
            \\assert rx"^([0-9]+)$".find("42")[0].end == 2
            \\assert rx"^<([0-9]+)>".find("<7>")[0].end == 3
        , .{count}), &.{});
        try testing.expectEqual(@as(u8, 0), ran.status);
        try testing.expectEqual(0, ran.stats.live_bytes);
        bytes.* = ran.stats.allocated_bytes;
    }
    try testing.expect(allocated[1] < 2 * allocated[0]);
}

test "entry stream captures are refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "stream rows() [] -> Stream[Int] { yield 1 }\nlet source = rows()\nproc use() [io] { for item in source { print $item } }\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, result.diagnostics[0].message, "capturing an entry stream") != null);
        },
    }
}

test "the verifier checks narrowed record views" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "type Visible = {z: Bool}\nlet wide = {a: 1, z: true}\nlet visible: Visible = wide\n");
    var m = try Mutable.init(arena, p);
    const view = m.find(0, .record_view);
    m.code[view].b = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "incompatible record view");
}

test "the verifier rejects an out of range cli parameter" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "cli main(name: Str) { print $name }\n");
    var m = try Mutable.init(arena, p);
    const inst = m.find(0, .cli_value);
    m.code[inst].b = 1;
    try expectRejected(arena, m.program(), "bad cli parameter index");
}

test "the verifier checks cli duration destinations" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "cli main(delay: Duration) { print $delay }\n");
    const params = try arena.dupe(ir.CliParam, p.cli.?);
    params[0].ty = .int;
    var malformed = p;
    malformed.cli = params;
    try expectRejected(arena, malformed, "bad cli destination");
}

test "the verifier checks map length operands" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let values = {[\"key\"]: 7}\nprint ${values.len()}\n");
    var m = try Mutable.init(arena, p);
    m.code[m.find(0, .map_len)].b = m.code[m.find(0, .const_int)].a;
    try expectRejected(arena, m.program(), "bad map_len");
}

test "the verifier checks cli minimum instructions and types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "cli main(n: Int = 2) with {parameters: {n: {min: 1}}} {}\n");
    var m = try Mutable.init(arena, p);
    m.code[m.find(0, .cli_validate)].b = 1;
    try expectRejected(arena, m.program(), "bad cli validation");
    const params = try arena.dupe(ir.CliParam, p.cli.?);
    params[0].ty = .bool;
    var malformed = p;
    malformed.cli = params;
    try expectRejected(arena, malformed, "bad cli minimum");
}

test "the verifier rejects malformed cli routing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "cli main one(name: Str) {}\ncli main two(count: Int) {}\n");
    var m = try Mutable.init(arena, p);
    const selected = m.find(0, .cli_selected);
    m.code[selected].b = 2;
    try expectRejected(arena, m.program(), "bad cli selection");
    const entries = try arena.dupe(ir.CliEntry, p.cli_entries);
    var malformed = p;
    malformed.cli_entries = entries;
    entries[1].params.start = 0;
    try expectRejected(arena, malformed, "bad cli parameter range");
    entries[1] = p.cli_entries[1];
    entries[1].path = entries[0].path;
    try expectRejected(arena, malformed, "duplicate cli path");
    const group_path = try arena.dupe([]const u8, &.{ "one", "child" });
    entries[1].path = group_path;
    try expectRejected(arena, malformed, "bad cli group parameters");
}

test "a deferred action cannot release another instruction's temporary" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "proc work() { print \"before\"; defer { print \"done\" } }\nwork()\n");
    var changed = try Mutable.init(arena, p);
    const reg = changed.find(1, .defer_register);
    const prior = changed.find(1, .const_str);
    changed.code[reg].d = changed.code[prior].a;
    try expectRejected(arena, changed.program(), "defer temporary used outside its action");
}

test "the verifier rejects malformed deferred control flow" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "proc work() { defer { print \"done\" } }\nwork()\n");
    var m = try Mutable.init(arena, p);
    const registration = m.find(1, .defer_register);
    const target = m.code[registration].a;
    m.code[registration].a += 1;
    try expectRejected(arena, m.program(), "bad defer control flow");
    m.code[registration].a = target;
    const skip = m.code[registration + 1].a;
    m.code[registration + 1].a = target;
    try expectRejected(arena, m.program(), "bad defer control flow");
    m.code[registration + 1].a = skip;
    const enter = m.find(1, .scope_enter);
    m.code[enter].op = .scope_leave;
    try expectRejected(arena, m.program(), "unbalanced cleanup scopes");
}

test "nominal fold propagation remains confined to recovery" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\error E = Bad
        \\pure step(value: Int) -> Result[Int, E] { Ok(value) }
        \\proc execute() -> Result[Int] { try { [1] |> fold(0) { |acc, item| step(acc + item)? } } }
        \\let _ = execute()
    ;
    const program = try prepared(arena, source);
    var mutated = try Mutable.init(arena, program);
    const function: u32 = for (program.functions, 0..) |item, index| {
        if (std.mem.eql(u8, item.name, "execute")) break @intCast(index);
    } else return error.TestUnexpectedResult;
    const unwrap = mutated.find(function, .result_unwrap);
    mutated.code[unwrap].d = ir.none;
    try expectRejected(arena, mutated.program(), "typed error cannot propagate to the return type");
}

test "the verifier confines stream suspension to producer frames" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "stream rows() [] -> Stream[Int] { yield 1 }\nproc main() { for item in rows() { let _ = item } }\n");
    var m = try Mutable.init(arena, p);
    const producer = for (m.functions, 0..) |f, i| {
        if (f.kind == .stream) break @as(u32, @intCast(i));
    } else return error.TestUnexpectedResult;
    const yielded = m.find(producer, .stream_yield);
    m.code[yielded].op = .resource_enter;
    try expectRejected(arena, m.program(), "unsupported stream control flow");
    m.code[yielded].op = .stream_yield;
    const opening = for (m.code, 0..) |inst, i| {
        if (inst.op == .stream_open) break i;
    } else return error.TestUnexpectedResult;
    m.code[opening].b = 0;
    try expectRejected(arena, m.program(), "bad stream producer");
}

test "the verifier requires matching stream slots for stream copies" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "stream rows() -> Stream[Int] { yield 1 }\nproc use(incoming: Stream[Int]) [error] { var values = rows(); values = incoming; let number = 3; for item in values { let _ = item } }\n");
    var m = try Mutable.init(arena, p);
    const function: u32 = for (m.functions, 0..) |f, i| {
        if (std.mem.eql(u8, f.name, "use")) break @intCast(i);
    } else return error.TestUnexpectedResult;
    const copy = m.find(function, .stream_copy);
    const number = m.find(function, .const_int);
    m.code[copy].b = m.code[number].a;
    try expectRejected(arena, m.program(), "bad stream copy source");
}

test "the verifier checks omitted stream arguments and default initialization" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "stream rows(required: Int, defaulted: Int = 7) [] -> Stream[Int] { yield required + defaulted }\nfor item in rows(1) { let _ = item }\n";
    const p = try prepared(arena, source);
    var m = try Mutable.init(arena, p);
    const open = m.find(0, .stream_open);
    const producer = m.code[open].b;
    const required_arg = m.code[open].d + 1;
    const supplied = m.extra[required_arg];
    m.extra[required_arg] = ir.none;
    try expectRejected(arena, m.program(), "missing required stream argument");
    m.extra[required_arg] = supplied;

    const branch = m.find(producer, .stream_default);
    m.code[branch].c = m.code[branch].b;
    try expectRejected(arena, m.program(), "a slot is read before it is written on some path");
}

test "the verifier accepts recursive fresh producer ownership" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "stream child() [] -> Stream[Int] { yield 1 }\nstream parent() [] -> Stream[Int] { yield @child() }\nproc main() { for n in parent() { let _ = n } }\n";
    const p = try prepared(arena, source);
    var m = try Mutable.init(arena, p);
    for (m.functions, 0..) |function, index| {
        if (function.kind != .stream) continue;
        for (m.code[function.code.start..function.code.end()]) |*instruction| {
            if (instruction.op != .stream_open) continue;
            instruction.b = @intCast(index);
            try testing.expectEqual(verify.Result.ok, try verify.verify(arena, m.program()));
            return;
        }
    }
    return error.TestUnexpectedResult;
}

test "the verifier rejects recursive ownership with stream parameters" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "stream leaf() -> Stream[Int] { yield 1 }\nstream forward(child: Stream[Int]) [error] -> Stream[Int] { yield @child }\nproc main() [error] { let source = leaf(); for value in forward(source) { let _ = value } }\n";
    const p = try prepared(arena, source);
    var m = try Mutable.init(arena, p);
    const function: u32 = for (m.functions, 0..) |f, i| {
        if (std.mem.eql(u8, f.name, "forward")) break @intCast(i);
    } else return error.TestUnexpectedResult;
    const args = for (m.code) |inst| {
        if (inst.op == .stream_open and inst.b == function) break inst.d;
    } else return error.TestUnexpectedResult;
    m.extra[args + 1] = 0;
    const own = m.find(function, .stream_own);
    m.code[own].op = .stream_open;
    m.code[own].b = function;
    m.code[own].d = args;
    try expectRejected(arena, m.program(), "recursive or deep stream delegation");
}

test "a test file may only declare at its top level" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const body = "test works { |ctx|\n  assert true\n}\n";
    const allowed = "use json\nlet a = 1\nconst b = 2\ntype T = Int\nproc f() {}\n";
    switch (try zxsh.prepare(arena, "t_test.xsh", try std.mem.concat(arena, u8, &.{ allowed, body }), .tests)) {
        .program => {},
        .rejected => |r| {
            for (r.diagnostics) |d| std.debug.print("unexpected diagnostic {s}: {s}\n", .{ d.code, d.message });
            return error.TestUnexpectedResult;
        },
    }
    for ([_][]const u8{ "cli main(name: Str = \"x\") { print $name }\n", "print \"top\"\n", "var v = 1\n", "if true { print \"x\" }\n" }) |line| {
        const text = try std.mem.concat(arena, u8, &.{ line, body });
        switch (try zxsh.prepare(arena, "t_test.xsh", text, .tests)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                try testing.expectEqualStrings("check.test-top-level", r.diagnostics[0].code);
            },
        }
        switch (try zxsh.prepare(arena, "t.xsh", text, .run)) {
            .program => {},
            .rejected => return error.TestUnexpectedResult,
        }
    }
}

test "native tests diagnose legacy procedures before checking the body" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "proc test_old(ctx: TestContext) -> Result[Unit] {}\n";
    switch (try zxsh.prepare(arena, "legacy.xsh", source, .tests)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.legacy-test-proc", r.diagnostics[0].code);
        },
    }
}

test "the verifier rejects a required cli list without a rest parameter" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "cli main(names: List[Str] = []) {}\n");
    const params = try arena.dupe(ir.CliParam, p.cli.?);
    params[0].default_text = null;
    var malformed = p;
    malformed.cli = params;
    try expectRejected(arena, malformed, "bad cli parameter type");
}

test "the verifier rejects malformed or colliding CLI forms" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "cli main(a: Int = 1, b: Int = 2) {}\n");
    const params = try arena.dupe(ir.CliParam, p.cli.?);
    var malformed = p;
    malformed.cli = params;
    params[0].form = .{ .option = "-long N" };
    try expectRejected(arena, malformed, "bad cli form");
    params[0].form = .{ .option = "--b N" };
    try expectRejected(arena, malformed, "duplicate cli option");
    params[0].form = .{ .option = "-a -a N" };
    try expectRejected(arena, malformed, "bad cli form");
    params[0].form = .{ .option = "--help N" };
    try expectRejected(arena, malformed, "reserved cli option");
}

test "a byte rest entry receives raw script arguments" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "proc main(...argv: List[Bytes]) { let count = argv.len()\nprint $count }\n";
    const p = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{"\xff"},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "raw.xsh", source),
    }, p);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("1\n", out.written());
    try testing.expectEqualStrings("", err.written());
}

test "the verifier rejects malformed indexed programs before execution" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, sample);
    // Function 1 is `add`, function 2 is `greet`.
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(1, .add)].b = m.functions[1].slots.len;
        try expectRejected(arena, m.program(), "arithmetic on incompatible slots");
    }
    {
        var m = try Mutable.init(arena, p);
        // The entry's `print $arg` comes after the loop, so the Int read by
        // `total < 3` is written on every path to it.
        const int_slot = m.code[m.find(0, .lt)].b;
        const operands = m.code[m.find(0, .print)].b;
        m.extra[operands + 1] = int_slot;
        try expectRejected(arena, m.program(), "print argument is not Str");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .jump)].a = m.functions[0].code.len + 3;
        try expectRejected(arena, m.program(), "jump target out of bounds");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .branch)].c = m.functions[0].code.len;
        try expectRejected(arena, m.program(), "branch target out of bounds");
    }
    {
        var m = try Mutable.init(arena, p);
        const ret = m.find(1, .ret);
        m.code[ret] = .{ .op = .copy, .a = m.code[ret].a, .b = m.code[ret].a };
        try expectRejected(arena, m.program(), "control falls off the end");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .call)].b = 0;
        try expectRejected(arena, m.program(), "not a callable function");
    }
    {
        var m = try Mutable.init(arena, p);
        const call = m.find(0, .call);
        m.extra[m.code[call].c] -= 1;
        try expectRejected(arena, m.program(), "call arity does not match");
    }
    {
        var m = try Mutable.init(arena, p);
        const call = m.find(0, .call);
        m.code[call].c = @intCast(m.extra.len);
        try expectRejected(arena, m.program(), "call operands out of bounds");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[2].kind = .pure;
        try expectRejected(arena, m.program(), "a pure function prints");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(1, .add)].span = ir.none;
        try expectRejected(arena, m.program(), "fallible instruction has no span");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .assert)].b = @intCast(m.assertions.len);
        try expectRejected(arena, m.program(), "bad assert");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[1].code.start += 1;
        try expectRejected(arena, m.program(), "do not partition");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[0].kind = .proc;
        try expectRejected(arena, m.program(), "not a parameterless entry");
    }
    {
        var m = try Mutable.init(arena, p);
        var empty = m.program();
        empty.global_types = &.{};
        empty.global_names = &.{};
        try expectRejected(arena, empty, "global 0 is not the List[Str]");
    }
    {
        var m = try Mutable.init(arena, p);
        m.global_types[0] = .int;
        try expectRejected(arena, m.program(), "global 0 is not the List[Str]");
    }
    {
        // The entry calls `greet`, function 2, whose slots are checked
        // before the call that reads its parameter types.
        var m = try Mutable.init(arena, p);
        m.functions[2].slots.start = @intCast(m.slot_types.len + 5);
        try expectRejected(arena, m.program(), "slot range out of bounds");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[1].slots = .{ .start = std.math.maxInt(u32) - 1, .len = 4 };
        try expectRejected(arena, m.program(), "slot range out of bounds");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[2].code.len = std.math.maxInt(u32);
        try expectRejected(arena, m.program(), "code range out of bounds");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(1, .add)].span = ir.none;
        m.code[m.find(0, .inc)].span = ir.none;
        try expectRejected(arena, m.program(), "fallible instruction has no span");
    }
    {
        // Reading the add's own destination reads a slot no path has
        // written yet.
        var m = try Mutable.init(arena, p);
        const add = m.find(1, .add);
        m.code[add].c = m.code[add].a;
        try expectRejected(arena, m.program(), "read before it is written");
    }
}

test "an invalid later declaration rejects the whole program before any effect" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\print "before"
        \\run touch marker
        \\pure bad() -> Int {
        \\  return "s"
        \\}
        \\
    ;
    switch (try zxsh.prepare(arena, "t.xsh", text, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
        },
    }
}

test "every syntax error is reported, not only the first" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    switch (try zxsh.prepare(arena, "t.xsh", "let = 1\nproc p() {\n  let = 2\n}\nlet = 3\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| try testing.expectEqual(@as(usize, 3), r.diagnostics.len),
    }
}

test "unsupported syntax is refused as unsupported, never reinterpreted" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_][]const u8{
        "stream ready() -> Stream[Int] { yield 1 }\nproc read() [] { var rows = ready(); for n in rows { rows = ready() } }\n",
        "stream ready() -> Stream[Int] { yield 1 }\nproc read(incoming: Stream[Int]) [] { var rows = ready(); rows = incoming; rows = ready() }\n",
        "export pure choose(value: Int = { let x = 1; x }) -> Int { value }\n",
        "proc choose(value = if true { return \"12\".parse_int()? } else { 4 }) -> Result[Int] { Ok(value) }\nprint ${choose()?}\n",
        "export pure choose(value: Int = if true { return 7 } else { 4 }) -> Int { value }\n",
        "proc choose(value = if true { fail \"failed\" } else { 4 }) -> Result[Int] { Ok(value) }\nprint ${choose()?}\n",
        "pure f(a: Int) -> Int { a }\nlet values = 1\nprint ${f(...values)}\n",
        "let row: Record? = {a: 1}\nlet fields = row?.keys()\n",
        "match 1 {\n}\n",
        "run printf @g\"*.txt\"\n",
        "let args = [\"printf\", \"ready\"]\nlet rows = run.stream @args\n",
        "type Plugin = module {\n  proc run()\n}\n",
        "let rows = run.stream @[\"ls\"]\n",
        "let v = Err(1)\n",
    };
    for (cases) |text| {
        switch (try zxsh.prepare(arena, "t.xsh", text, .run)) {
            .program => {
                std.debug.print("accepted unsupported source: {s}\n", .{text});
                return error.TestUnexpectedResult;
            },
            .rejected => |r| try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code),
        }
    }
}

test "a set literal is reported with the set.from call that replaces it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { source: []const u8, note: []const u8 }{
        .{ .source = "let s = {1, 2}\n", .note = "write `set.from([1, 2])`" },
        .{ .source = "let x = 1\nlet s = {x, 2}\n", .note = "write `set.from([x, 2])`" },
        .{ .source = "let x = 1\nlet s = {x, true}\n", .note = "write `set.from([x, true])`" },
        .{ .source = "let s = {(1 + 2), 3}\n", .note = "write `set.from([(1 + 2), 3])`" },
        .{ .source = "let s = {1 +\n 2, 3}\n", .note = "write `set.from([1 +\n 2, 3])`" },
        .{ .source = "let x = 1\nlet s = {x + 1, 2}\n", .note = "write `set.from([x + 1, 2])`" },
        .{ .source = "let xs = [true]\nlet s = {x or\nfalse for x in xs}\n", .note = "write `set.from([x or\nfalse for x in xs])`" },
    };
    for (cases) |case| {
        switch (try zxsh.prepare(arena, "t.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings("parse.set-literal", r.diagnostics[0].code);
                try testing.expectEqualStrings(case.note, r.diagnostics[0].note.?);
            },
        }
    }
}

test "unanchored map defaults preserve shadow and arity refusals" {
    const cases = [_][]const u8{
        "pure choose(value = map.empty(1)) -> Int { 1 }\n",
        "type Maps = {empty: Int}\nlet map = Maps(empty: 7)\npure choose(value = map.empty()) -> Int { 1 }\n",
    };
    for (cases) |source| {
        var state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer state.deinit();
        switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                const refused = for (result.diagnostics) |diagnostic| {
                    if (std.mem.eql(u8, diagnostic.code, "zxsh.unsupported")) break true;
                } else false;
                try testing.expect(refused);
            },
        }
    }
}

test "generic aliases of non-record types keep their applied types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\error Trouble = Missing(reason: Str)
        \\type Outcome[T] = Result[T, Trouble]
        \\type Items[T] = List[T]
        \\nominal type Brand = {value: Int}
        \\type Tagged[T] = Brand
        \\pure inferred() -> Outcome[Int] { Err(.Missing("inferred")) }
        \\let words: Items[Str] = ["x", "y"]
        \\let tag: Tagged[Str] = Brand(value: 4)
        \\let again: Tagged[Int] = tag
        \\match inferred() { Err(Trouble.Missing {reason}) => print $reason; else => print "unexpected" }
        \\print ${words.len() + again.value}
        \\
    , &.{});
    try testing.expectEqualStrings("inferred\n6\n", ran.stdout);
}

test "a generic alias cannot silently flatten nested optionals" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try expectRefusedSource(arena_state.allocator(), "type Maybe[T] = T?\nlet a: Maybe[Int?] = 4\n");
}

test "UInt error payloads convert checked integers and reject negatives" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\error Failure = Rejected(message: Str, code: UInt)
        \\proc make(payload, count: Int) -> Result[Unit, Failure] {
        \\  let _ = payload
        \\  Err(Failure.Rejected(code: count, message: "failed"))
        \\}
        \\match make(7, 3) { Err(Failure.Rejected {message, code}) => print $message $code; else => print "other" }
        \\let negative = make("kept", -1)
        \\print "unreachable"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("failed 3\n", ran.stdout);
    try expectRefusedSource(arena_state.allocator(), "error F = Rejected(code: UInt)\nproc make() -> Result[Unit, F] { Err(F.Rejected(3)) }\nmatch make() { Err(F.Rejected {code: 3}) => print \"three\"; else => print \"other\" }\n");
}

test "constructor contexts add no diagnostics for an unknown schema argument" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const plain = try zxsh.prepare(state.allocator(), "unknown-argument.xsh", "type Box[T] = {value: T}\nlet a: Box[Nope] = 1\n", .run);
    for ([_][]const u8{
        "type Box[T] = {value: T}\nlet a: Box[Nope] = {value: 1}\n",
        "type Box[T] = {value: T}\nlet a: Box[Nope] = Box(value: 1)\nlet b = a\n",
    }) |source| {
        const result = try zxsh.prepare(state.allocator(), "unknown-argument.xsh", source, .run);
        try testing.expectEqual(plain.rejected.diagnostics.len, result.rejected.diagnostics.len);
        for (result.rejected.diagnostics) |diagnostic| try testing.expectEqualStrings("check.unknown-type", diagnostic.code);
    }
}

test "declared schema slots ground nested and receiver constructors" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\type Marker[T] = {name: Str}
        \\type Inner[T] = {value: T?}
        \\type Outer[T] = {inner: Inner[T], markers: List[Marker[T]], anchor: T}
        \\pure marker() -> Marker[Int] { Marker(name: "return") }
        \\pure boxed(value) -> Inner[Str] { Inner(value: value) }
        \\let nested = Outer(inner: Inner(value: null), markers: [Marker(name: "list")], anchor: 7)
        \\let declared: List[Marker[Int]] = []
        \\let alias = declared
        \\let pushed = alias.push(Marker(name: "receiver"))
        \\print ${nested.inner.value ?? nested.anchor} ${nested.markers[0].name}
        \\print ${marker().name} ${boxed("s").value ?? "none"} ${pushed[0].name}
        \\
    , &.{});
    try testing.expectEqualStrings("7 list\nreturn s receiver\n", ran.stdout);
}

test "command plans validate environment list entries before the next statement" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let plan = process.command_argv("true", ["true"], env: {NAMES: ["a", "b"]})
        \\print "built"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "an environment list value must be a List[Path], found an item of type Str") != null);
}

test "nested phantom aliases share expansions within a bounded arena and preserve distinct arguments" {
    const storage = try testing.allocator.alloc(u8, 16 * 1024 * 1024);
    defer testing.allocator.free(storage);
    var buffer = std.heap.FixedBufferAllocator.init(storage);
    const arena = buffer.allocator();
    var source: std.Io.Writer.Allocating = .init(arena);
    try source.writer.writeAll("type P0[T] = {n: Int}\n");
    for (1..31) |level| {
        try source.writer.print("type P{d}[T] = P{d}[P{d}[T]]\n", .{ level, level - 1, level - 1 });
    }
    try source.writer.writeAll(
        \\type Box[T] = {item: T}
        \\type Pair[T] = {left: Box[T], right: Box[Str]}
        \\pure f(x: Pair[P30[Int]]) -> Int { x.left.item.n + x.right.item.byte_len() }
        \\print f({left: {item: {n: 1}}, right: {item: "ab"}})
        \\
    );
    const ran = try runCounted(arena, source.written(), &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("3\n", ran.stdout);
}

test "a literal receiver cannot ground a phantom constructor argument" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    try expectFirstCode(arena_state.allocator(), "type Marker[T] = {name: Str}\nlet values = [{name: \"plain\"}]\nlet more = values.push(Marker(name: \"x\"))\n", "check.constructor-inference");
}

test "generic constructor constants and named spreads prepare concrete records" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\type Box[T] = {value: T?, items: List[T] = []}
        \\type Table[K, V] = {entries: Map[K, V]}
        \\const empty: Box[Int] = Box(value: null)
        \\const spread = Box(...{value: "text"})
        \\let table = Table(entries: {[2]: "two"})
        \\let merged = Box(...{value: 4}, items: [5])
        \\print ${empty.value ?? 1} ${spread.value ?? "none"} ${table.entries[2]} ${merged.items[0]}
        \\
    , &.{});
    try testing.expectEqualStrings("1 text two 5\n", ran.stdout);
}

test "annotated parameter defaults ground phantom constructor parameters" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ran = try runCounted(arena,
        \\type Tag[T] = {label: Str}
        \\pure label(value: Tag[Int] = Tag(label: "default")) -> Str { value.label }
        \\proc show(tags: List[Tag[Str]] = [Tag(label: "list")]) { print ${tags[0].label} }
        \\proc maybe(tag: Tag[Int]? = Tag(label: "optional")) { print ${tag?.label ?? "none"} }
        \\print (label())
        \\print (label(Tag(label: "explicit")))
        \\show()
        \\maybe()
        \\
    , &.{});
    try testing.expectEqualStrings("default\nexplicit\nlist\noptional\n", ran.stdout);
    try expectDiagnostic(arena, "type Box[T] = {value: T}\npure read(m: Box[Int] = Box(value: \"bad\")) -> Int { m.value }\n", "check.type-mismatch");
    try expectDiagnostic(arena, "type Tag[T] = {label: Str}\npure read(m = Tag(label: \"bare\")) -> Str { m.label }\n", "check.constructor-inference");
}

test "generic constructor constants resolve dependencies before binding field types" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const schema = "type Box[T] = {value: T}\n";
    const ran = try runCounted(arena, schema ++
        \\const boxed = Box(value: one)
        \\const one = 1
        \\const nested = Box(value: boxed)
        \\const copied = Box(value: nested.value.value)
        \\const words: List[Str] = ["a", "b"]
        \\const items = Box(value: words)
        \\print ${copied.value} ${items.value[1]}
        \\
    , &.{});
    try testing.expectEqualStrings("1 b\n", ran.stdout);
    try expectFirstCode(arena, schema ++ "let n = 4\nconst b = Box(value: n)\n", "check.const");
    try expectFirstCode(arena, schema ++ "const n = b.value\nconst b = Box(value: n)\n", "check.const");
    const mismatch = schema ++ "const n = 1\nconst b: Box[Str] = Box(value: n)\n";
    try expectFirstCode(arena, mismatch, "check.const");
    try expectDiagnostic(arena, mismatch, "check.type-mismatch");
    try expectRefusedSource(arena, schema ++ "pure make(x) { Box(...{value: x}) }\nlet _ = make(1)\n");
}

test "a forward constant must finish its own constructor inference before another constructor can use it" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const schema = "type Box[T] = {value: T}\n";
    for ([_][]const u8{
        "const outer = Box(value: inner)\nconst inner = Box(value: 1)\n",
        "const outer = Box(value: inner.value)\nconst inner = Box(value: 1)\n",
        "const outer = Box(value: alias)\nconst alias = inner\nconst inner = Box(value: 1)\n",
        "type Plain = {value: Int}\nconst outer = Plain(value: inner.value)\nconst inner = Box(value: 1)\n",
    }) |source| try expectFirstCode(arena, try std.mem.concat(arena, u8, &.{ schema, source }), "check.const");
    const ran = try runCounted(arena, schema ++
        \\const first = Box(value: later.value)
        \\const later: Box[Int] = Box(value: 4)
        \\const value = ready.value
        \\const copy = Box(value: ready)
        \\const ready = Box(value: 7)
        \\print ${first.value} $value ${copy.value.value}
        \\
    , &.{});
    try testing.expectEqualStrings("4 7 7\n", ran.stdout);
}

test "generic constructors refuse unsupported contextual relationships" {
    const cases = [_][]const u8{
        "type Marker[T] = {name: Str}\nvar markers: List[Marker[Int]] = []\nmarkers = [Marker(name: \"assigned\")]\n",
        "type Marker[T] = {name: Str}\nlet first: Marker[Int] = Marker(name: \"a\")\nlet more = [first].push(Marker(name: \"b\"))\n",
        "type Box[T] = {value: T?}\ntype Other[T] = {value: T?}\npure read(box: Other[Int]) -> Int { box.value ?? 1 }\nlet _ = read(Box(value: null))\n",
        "type Box[T] = {value: T, items: List[T]? = []}\npure boxed(value) { Box(value:) }\nlet _ = boxed(1)\n",
        "type Box[T] = {item: T?, anchor: T}\npure make(item, anchor) { Box(item: item, anchor: anchor) }\nlet _ = make(null, \"ok\")\n",
    };
    for (cases) |source| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code),
        }
    }
}

test "a fallible inferred procedure preserves its success and failure values" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\proc choose(bad: Bool) { if bad { fail "bad" }; 7 }
        \\print ${choose(false)?}
        \\match choose(true) {
        \\  Ok(value) => print $value
        \\  Err(problem) => print $problem.message
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("7\nbad\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "inferred duration division keeps its canonical result" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "pure half(value, divisor: Int) { value / divisor }\nprint half(8s, 2)\n";
    const ran = try runCounted(arena_state.allocator(), source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("4s\n", ran.stdout);
}

test "a place assignment retains its unchecked target refusal after a parse refusal" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try zxsh.prepare(arena_state.allocator(), "t.xsh", "var a = {x: 1}\na.x = 2\nmatch 1 {}\n", .run);
    switch (result) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| {
            var found = false;
            for (rejected.diagnostics) |d| {
                if (std.mem.eql(u8, d.code, "zxsh.unsupported") and std.mem.indexOf(u8, d.message, "assignment whose target type could not be checked") != null) found = true;
            }
            try testing.expect(found);
        },
    }
}

test "map element assignment preserves aliases" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\var original: Map[Int] = {x: 1}
        \\var changed = original
        \\changed["x"] = 2
        \\print ${original.get("x")?} ${changed.get("x")?}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("1 2\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "generic locals check each compound result against the original storage type" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const ran = try runCounted(arena,
        \\pure bump(a, b) { var x = a; x += b; x *= b; x -= b; x /= b; x }
        \\pure append(a, b) { var x = a; x += b; x }
        \\pure scale(a, b) { var x = a; x *= b; x /= b; x }
        \\assert bump(10, 2) == 11
        \\assert bump(1.5, 2.0) == 2.5
        \\assert append("a", "b") == "ab"
        \\let input = [1]
        \\assert append(input, [2]) == [1, 2]
        \\assert input == [1]
        \\assert scale(2s, 2) == 2s
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    for ([_][]const u8{
        "pure f(a,b) { var x = a; x += b; x }\nlet _ = f([1], [true])\n",
        "pure f(a,b) { var x = a; x -= b; x }\nlet n: UInt = 1\nlet _ = f(n, n)\n",
        "pure f(a,b) { var x = a; x *= b; x }\nlet _ = f(1, 2s)\n",
        "pure f(a,b) { var x = a; x /= b; x }\nlet _ = f(2s, 1s)\n",
        "pure f(a,b) { var x = a; x /= b; x }\nlet _ = f(1.5, 1)\n",
    }) |source| {
        const result = try zxsh.prepare(arena, "compound.xsh", source, .run);
        try testing.expect(result == .rejected);
        try testing.expect(!result.rejected.hasUnsupported());
        try testing.expectEqualStrings("check.operator-type", result.rejected.diagnostics[0].code);
    }
}

test "inferred places retain the receiver storage contract at each call" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const replace = "pure replace(items, key, value) { var local = items; local[key] = value; local }\n";
    const ran = try runCounted(arena, replace ++
        \\pure f(r) { var x = r; x.value += 2 }
        \\pure bump(r, step) { var x = r; x.value += step; x }
        \\let input = [1, 2]
        \\assert replace(input, 0, 7) == [7, 2]
        \\let key: UInt = 0
        \\assert replace(input, key, 7) == [7, 2]
        \\assert input == [1, 2]
        \\let table = replace({["k"]: "old"}, "k", "new")
        \\assert table["k"] == "new"
        \\assert bump({value: 1.5}, 2.0).value == 3.5
        \\assert bump({value: 5}, 3).value == 8
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    for ([_][]const u8{
        replace ++ "let _ = replace([1], 0, \"wrong\")\n",
        replace ++ "let _ = replace([1], \"key\", 0)\n",
        replace ++ "let _ = replace(\"text\", 0, \"x\")\n",
        replace ++ "let _ = replace({name: 1}, \"name\", 2)\n",
        replace ++ "let _ = replace({[\"k\"]: 1}, 0, 2)\n",
        "pure bad(r) { var x = r; x.value += 2; x }\nlet _ = bad({value: true})\n",
        "pure bad(r, n) { var x = r; x.value += n; x }\nlet n: UInt = 5\nlet _ = bad({value: n}, n)\n",
    }) |source| {
        const result = try zxsh.prepare(arena, "bad-place.xsh", source, .run);
        try testing.expect(result == .rejected);
        try testing.expect(!result.rejected.hasUnsupported());
        try testing.expect(std.mem.startsWith(u8, result.rejected.diagnostics[0].code, "check."));
    }
}

test "inferred map assignment checks signed selectors before writing" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc replace(items, key: Int, value) [error] { var copy = items; copy[key] = value; copy }
        \\var table: Map[UInt, Str] = {}
        \\table[0] = "original"
        \\let _ = replace(table, -1, "ignored failure")
        \\let first = replace(table, 0, "zero")?
        \\assert table[0] == "original"
        \\print ${first[0]}
        \\let last = replace(table, 9223372036854775807, "last")?
        \\print ${last[9223372036854775807]}
        \\let _ = replace(table, -1, "bad")?
        \\print "unreachable"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("zero\nlast\n", ran.stdout);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "schema check failed: expected UInt, found Int") != null);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "a print splice reports the list display conversion" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "print @args\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| try testing.expectEqualStrings("check.display-conversion", r.diagnostics[0].code),
    }
}

test "a refused module call does not check its target-typed variant arguments" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "archive.extract(p\"a.tar\", p\"out\", .Tar)\narchive.compress(p\"a\", p\"b.gz\", collision: .Replace)\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => {},
        .rejected => |rejected| for (rejected.diagnostics) |d| {
            try testing.expect(!std.mem.eql(u8, d.code, "check.inferred-variant"));
        },
    }
}

test "an assignment retains its refusal when its root type was refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "let empty: Map[Unit] = {}\nvar values = empty\nvalues[\"x\"] = 2\n";
    const result = try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run);
    switch (result) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| {
            var found = false;
            for (rejected.diagnostics) |d| {
                if (std.mem.eql(u8, d.code, "zxsh.unsupported") and std.mem.indexOf(u8, d.message, "assignment whose target type could not be checked") != null) found = true;
            }
            try testing.expect(found);
        },
    }
}

test "generic schema arguments are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "let value: Any = 1\nlet _ = value.require_stripped(Result[Int])?\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "a generic schema argument") != null);
        },
    }
}

test "a queue iterates in push order without mutating its source list" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let input = ["a", "b"]
        \\let work = input.to_queue()
        \\var seen: List[Str] = []
        \\for item in work {
        \\  seen += [item]
        \\  if item == "a" { work.push("c") }
        \\}
        \\assert seen == ["a", "b", "c"]
        \\assert input == ["a", "b"]
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "pushing distinguishes a drained queue from an abandoned loop" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    for ([_][]const u8{ "", "break" }, [_][]const u8{ "the queue was already drained to its end", "queue stream was canceled" }) |body, message| {
        const text = try std.fmt.allocPrint(state.allocator(), "let work = [1, 2].to_queue()\nfor item in work {{ print $item; {s} }}\nwork.push(3)\n", .{body});
        const ran = try runCounted(state.allocator(), text, &.{});
        try testing.expectEqual(@as(u8, 3), ran.status);
        try testing.expect(std.mem.indexOf(u8, ran.stderr, message) != null);
    }
}

test "a queue starts newly pushed work before a slower sibling finishes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let work = ["slow", "fast"].to_queue()
        \\var seen: List[Str] = []
        \\for name in work |> par-map(jobs: 2) { |name|
        \\  if name == "slow" { time.sleep(300ms) }
        \\  name
        \\} {
        \\  seen += [name]
        \\  if name == "fast" { work.push("new") }
        \\}
        \\print (seen.join(","))
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqualStrings("fast,new,slow\n", ran.stdout);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "parallel queue faults identify the dispatched item" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\for value in [2, 0].to_queue() |> par-map(jobs: 2) { |n| 10 / n } {
        \\  print $value
        \\}
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "item 1 failed: division by zero") != null);
}

test "caught errors survive storage in a record's map" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Settlement = {causes: Map[Error]}
        \\var causes: Map[Error] = {}
        \\match "bad".parse_int() {
        \\  Err(failure) => { causes = causes.set("task", failure) }
        \\  Ok(_) => { exit 1 }
        \\}
        \\let saved = Settlement(causes:)
        \\assert saved.causes.get("missing") is Err(_)
        \\assert saved.causes.get("task") is Ok(_)
        \\let item = saved.causes.get("task")?
        \\assert item.message != ""
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "map types with Unit values are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "type Dict = Map[Int, Unit]\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "this map type") != null);
        },
    }
}

test "lowered stats values satisfy erased Record but are not maps" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure stats(blobs: Map[Int]) -> Any {
        \\  {blanks: 1, blobs: blobs, code: 2, comments: 3}
        \\}
        \\pure verify(blobs: Map[Int]) -> Bool {
        \\  let value = stats(blobs)
        \\  let record = value is Record
        \\  let map = value is Map[Any]
        \\  let required = value.require(Record) is Ok(_)
        \\  record and !map and required
        \\}
        \\let empty: Map[Int] = {}
        \\assert verify(empty)
        \\assert verify({x: 1})
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
}

test "record schema requirements accept nested selected types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const result = try zxsh.prepare(arena_state.allocator(), "t.xsh", "type I = {a: Int}\ntype R = {inner: I, values: List[I], maybe: I?}\nlet x: Record = {inner: {a: 1}, values: [{a: 2}], maybe: null}\nlet _ = x.require(R)?\n", .run);
    switch (result) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    }
}

test "record schema requirements validate nested record list and optional values" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "type Child = {value: Int}\ntype Schema = {item: Child, items: List[Child], maybe: Child?}\nlet raw: Record = {item: {value: 5}, items: [{value: 7}], maybe: null, extra: true}\nlet checked = raw.require(Schema)?\nprint ${checked.item.value + checked.items[0].value}\n";
    const p = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, p);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("12\n", out.written());
    try testing.expectEqualStrings("", err.written());
}

test "schema method modes do not change collection type patterns" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\enum State: Str { Ready = "ready" }
        \\type Item = {state: State}
        \\let raw: Any = {state: "ready", future: 1}
        \\let preserved = raw.require(Item)?
        \\let stripped = raw.require_stripped(Item)?
        \\let exact = stripped.require_exact(Item)?
        \\print ${json.encode(preserved)?}
        \\print ${json.encode(exact)?}
        \\if let Err(_) = raw.require_exact(Item) { print "extra field" }
        \\pure label(rows: Any) -> Str {
        \\  match rows {
        \\    _ is List[State] => return "wrong"
        \\    _ is List[Str] => return "strings"
        \\    else => return "wrong"
        \\  }
        \\}
        \\print (label(["ready"]))
        \\
    ;
    const ran = try runCounted(arena, source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("{\"future\":1,\"state\":\"ready\"}\n{\"state\":\"ready\"}\nextra field\nstrings\n", ran.stdout);
}

test "record schema walk retains deep optional paths" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var source: std.Io.Writer.Allocating = .init(arena);
    const w = &source.writer;
    try w.writeAll("type T0 = {x: Int}\nlet ok0 = {x: 1}\nlet bad0 = {x: \"bad\"}\n");
    for (1..128) |i| {
        try w.print("type T{d} = {{x: T{d}?}}\nlet ok{d} = {{x: ok{d}}}\nlet bad{d} = {{x: bad{d}}}\n", .{ i, i - 1, i, i - 1, i, i - 1 });
    }
    try w.writeAll("let ok: Record = ok127\nlet bad: Record = bad127\nlet accepted = ok.require(T127)\nlet rejected = bad.require(T127)\nmatch accepted { Ok(_) => print \"accepted\"; Err(_) => print \"wrong\" }\nmatch rejected { Err(_) => print \"rejected\"; Ok(_) => print \"wrong\" }\nlet _ = bad.require(T127)?\n");
    const text = source.written();
    const p = try prepared(arena, text);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", text),
    }, p);
    try testing.expectEqual(@as(u8, 3), status);
    try testing.expectEqualStrings("accepted\nrejected\n", out.written());
    var expected: std.Io.Writer.Allocating = .init(arena);
    try expected.writer.writeAll("schema check failed at x");
    for (0..127) |_| try expected.writer.writeAll(".x");
    try expected.writer.writeAll(": expected Int, found Str");
    try testing.expect(std.mem.indexOf(u8, err.written(), expected.written()) != null);
}

test "record schema requirement Results can be stored and matched" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "type Child = {value: Int}\ntype Schema = {item: Child, items: List[Child], maybe: Child?}\nlet raw: Record = {item: {value: 5}, items: [{value: 7}], maybe: null}\nlet accepted = raw.require(Schema)\nlet checked = accepted?\nprint ${checked.item.value + checked.items[0].value}\nlet wrong: Record = {item: {value: \"wrong\"}, items: [], maybe: null}\nlet rejected = wrong.require(Schema)\nmatch rejected {\n  Err(_) => print \"rejected\"\n  Ok(_) => print \"unexpected\"\n}\n";
    const prepared_result = try zxsh.prepare(arena, "t.xsh", source, .run);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ prepared_result, 0 });
    const p = switch (prepared_result) {
        .program => |program| program.ir,
        .rejected => return error.TestUnexpectedResult,
    };
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, p);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("12\nrejected\n", out.written());
    try testing.expectEqualStrings("", err.written());
}

test "map schema aliases validate values and support chained lookups" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\type Object = Map[Str, Any]
        \\type Counts = Map[Str, Int]
        \\let raw = json.decode("{\"tools\":{\"name\":\"hello\",\"enabled\":true}}")?
        \\let tools = raw.require(Object)?.get("tools")?.require(Object)?
        \\print tools.get("name")?.require(Str)?
        \\let x: Any = [1]
        \\assert x.require(Counts) is Err(_)
        \\assert x.require(Object) is Err(_)
        \\assert tools.get("missing") is Err(_)
        \\let row: Any = {n: 7}
        \\print row.require(Counts)?.get("n")?
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("hello\n7\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "UInt widens to nullable Int without widening nullable or unrelated inputs" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\pure widen(n: UInt, unused: Bool) -> Int? { n }
        \\pure checked(n: UInt) -> Result[UInt, Error] { Ok(n) }
        \\pure present(reply: Result[UInt, Error]) -> Int? {
        \\  if let Ok(found) = reply { found } else { null }
        \\}
        \\pure use_it(i: Int?) -> Int { i ?? -1 }
        \\let last: UInt = "9223372036854775807".parse_uint()?
        \\let assigned: Int? = last
        \\assert assigned == 9223372036854775807
        \\assert use_it(last) == 9223372036854775807
        \\assert widen(0, false) == 0
        \\assert present(checked(last)) == 9223372036854775807
        \\assert "9223372036854775808".parse_uint() is Err(_)
        \\assert "18446744073709551615".parse_uint() is Err(_)
    ;
    const ran = try runCounted(arena, source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
    try expectDiagnostic(arena, "pure bad(n: UInt?) -> Int? { n }\n", "check.type-mismatch");
    try expectDiagnostic(arena, "pure bad(n: UInt) -> Str? { n }\n", "check.type-mismatch");
    try expectDiagnostic(arena, "pure bad(n: Bool) -> Int? { n }\n", "check.type-mismatch");

    var mutable = try Mutable.init(arena, try prepared(arena, source));
    const widen: u32 = for (mutable.functions, 0..) |function, i| {
        if (std.mem.eql(u8, function.name, "widen")) break @intCast(i);
    } else return error.TestUnexpectedResult;
    mutable.code[mutable.find(widen, .ret)].a = 1;
    try expectRejected(arena, mutable.program(), "return value does not match the return type");
}

test "match on Any checks every record field before binding nested JSON members" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Member = {key: Str, value: Any}
        \\type Object = {members: List[Member]}
        \\pure classify(value: Any) -> Str {
        \\  match value {
        \\    _ is Null => "null"
        \\    items is List[Any] => "array"
        \\    node is Object => [entry.key for entry in node.members].join(",")
        \\    else => "other"
        \\  }
        \\}
        \\print classify(null)
        \\print classify(["a"])
        \\print classify({members: [{key: "a", value: false}]})
        \\print classify(json.decode("{\"members\":[{\"value\":2,\"key\":\"b\"}],\"extra\":true}")?)
        \\print classify(json.decode("{\"members\":[{\"value\":1,\"key\":\"ok\"},{\"value\":2,\"key\":false}]}")?)
        \\print classify(json.decode("{\"members\":[{\"key\":\"missing\"}]}")?)
        \\print classify(json.decode("{\"members\":{}}")?)
        \\print classify(json.decode("{\"other\":[]}")?)
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("null\narray\na\nb\nother\nother\nother\nother\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "record type patterns on Any check the value's fields" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(), "type R = {a: Int}\nlet x: Any = {a: 1}\nlet y: Any = {a: \"one\"}\nassert x is R\nlet refused = y is R\nassert !refused\n", &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Result type patterns on Any are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "let x: Any = 1\nlet b = x is Result[Int]\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "a non-scalar type pattern") != null);
        },
    }
}

test "a refused record in a block does not create a stray brace diagnostic" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "test example {\n  let x = {a: 1, key: key for key in [\"name\"]}\n  print 1\n}\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
        },
    }
}

test "destructuring a refused value reports only the refusal" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const sources = [_][]const u8{
        "let r = [1].bogus_method()\nlet {a: p, ..} = r\nassert p\n",
        "let r = [1].bogus_method()\n{\n  let {a: {b: p}, c} = r\n  assert p, c\n}\n",
    };
    for (sources) |source| {
        switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            },
        }
    }
}

test "a module function in an inferred callable list retains its import" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "implementation.xsh", .data = "##! Impl.\n## Renders.\nexport pure render(value: Str) -> Str { value }\n" });
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    var env: std.process.Environ.Map = .init(arena);
    try env.put("XSH_MODULE_PATH", root);
    const path = try std.fs.path.join(arena, &.{ root, "main.xsh" });
    const source = "use implementation\nlet callbacks = [implementation.render]\nassert callbacks[0](\"demo\") == \"demo\"\n";
    const result = (try zxsh.prepareScript(arena, testing.io, &env, path, source, .run)).prepared;
    const program = switch (result) {
        .program => |p| p.ir,
        .rejected => return error.TestUnexpectedResult,
    };
    const status, _ = try execute(arena, program);
    try testing.expectEqual(@as(u8, 0), status);

    switch ((try zxsh.prepareScript(arena, testing.io, &env, path, "use implementation\nlet f = [implementation.render, 1]\nprint 1\n", .run)).prepared) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expectEqualStrings("a function used as a value is not supported by zxsh yet", r.diagnostics[0].message);
        },
    }
}

test "an imported module can export a function named require" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "helper.xsh",
        .data = "##! Helper.\n## Returns its argument.\nexport pure require(value: Str) -> Str { value }\n",
    });
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    var env: std.process.Environ.Map = .init(arena);
    try env.put("XSH_MODULE_PATH", root);
    const path = try std.fs.path.join(arena, &.{ root, "main.xsh" });
    const source = "use helper as record\nassert record.require(\"demo\") == \"demo\"\n";
    const result = (try zxsh.prepareScript(arena, testing.io, &env, path, source, .run)).prepared;
    const program = switch (result) {
        .program => |p| p.ir,
        .rejected => return error.TestUnexpectedResult,
    };
    const status, _ = try execute(arena, program);
    try testing.expectEqual(@as(u8, 0), status);
}

test "test children search the inherited module path, then the test file's project roots" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "project/tests");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "project/xsht-config.ini", .data = "module_path = lib\n  .\n" });
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const entry = try std.fs.path.join(arena, &.{ root, "project/tests/t.xsh" });
    const expected = try std.fmt.allocPrint(arena, "/inherited:{s}/project/lib:{s}/project", .{ root, root });
    try testing.expectEqualStrings(expected, (try zxsh.loader.childModulePath(arena, testing.io, root, entry, "/inherited")).?);
    try testing.expectEqualStrings(expected, (try zxsh.loader.childModulePath(arena, testing.io, root, entry, expected)).?);
    const with_empty = try std.fmt.allocPrint(arena, ":/inherited::{s}/project/lib:{s}/project", .{ root, root });
    try testing.expectEqualStrings(with_empty, (try zxsh.loader.childModulePath(arena, testing.io, root, entry, ":/inherited:")).?);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "project/xsht-config.ini", .data = "module_path = lib:shadow\n" });
    try testing.expectEqual(@as(?[]const u8, null), try zxsh.loader.childModulePath(arena, testing.io, root, entry, "/inherited"));
    const alone = try std.fs.path.join(arena, &.{ root, "t.xsh" });
    try testing.expectEqual(@as(?[]const u8, null), try zxsh.loader.childModulePath(arena, testing.io, root, alone, null));
}

test "native tests share module roots with spawned scripts without changing the worker" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    var env: std.process.Environ.Map = .init(arena);
    try env.put("CHILD", tool);
    try env.put("XSH_MODULE_PATH", "/inherited");
    const text =
        \\test child { |ctx|
        \\  let source = "let roots = env.get(\"XSH_MODULE_PATH\")?\nprint $roots\n"
        \\  let exe = env.get("CHILD")?
        \\  let script = test.temp_file(ctx, name: "child.xsh", contents: bytes.from_text(source))?
        \\  let explicit = run.capture --text $exe $script
        \\  assert explicit.stdout == "/inherited:/configured\n", explicit.stderr
        \\  let replaced = test.run_script(ctx, source, env: {XSH_MODULE_PATH: "/override"})?
        \\  assert replaced.stdout == "/override\n", replaced.stderr
        \\  let normal = test.run_script(ctx, source)?
        \\  assert normal.stdout == explicit.stdout, normal.stderr
        \\  assert env.get("XSH_MODULE_PATH")? == "/inherited:/configured"
        \\}
        \\
    ;
    const p = try prepared(arena, text);
    const index = for (p.functions, 0..) |function, i| {
        if (function.kind == .@"test") break i;
    } else return error.TestUnexpectedResult;
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
    const outcome = try zxsh.eval.runTest(arena, .{
        .gpa = testing.allocator, .io = testing.io, .out = &out.writer, .err = &err.writer,
        .executable = "zxsht", .args = &.{}, .env = &env,
        .source = try zxsh.Source.init(arena, "t.xsh", text),
        .scripts = .{ .xsh_bin = tool, .temp_root = root, .module_path = "/inherited:/configured", .deadline = .none, .records = &records },
    }, p, @intCast(index), "child");
    try testing.expectEqualStrings("", err.written());
    try testing.expect(outcome == .passed);
    try testing.expectEqualStrings("/inherited", env.get("XSH_MODULE_PATH").?);
    try testing.expectEqual(2, records.items.len);
    for (records.items, [_][]const u8{ "/override", "/inherited:/configured" }) |record, expected| {
        try testing.expect(!record.inherited_environment_changed);
        try testing.expectEqual(1, record.environment.len);
        try testing.expectEqualStrings("XSH_MODULE_PATH", record.environment[0].name);
        try testing.expectEqualStrings(expected, record.environment[0].value);
    }
}

test "indexing a module with a runtime key is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "implementation.xsh", .data = "##! Impl.\n## Renders.\nexport pure render(value: Str) -> Str { value }\n" });
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    var env: std.process.Environ.Map = .init(arena);
    try env.put("XSH_MODULE_PATH", root);
    const path = try std.fs.path.join(arena, &.{ root, "main.xsh" });
    switch ((try zxsh.prepareScript(arena, testing.io, &env, path, "use implementation\nlet key = \"render\"\nlet value = implementation[key]\n", .run)).prepared) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expectEqualStrings("a module used as a value is not supported by zxsh yet", r.diagnostics[0].message);
        },
    }
}

test "static module bindings preserve visible exports and check widened calls" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "implementation.xsh",
        .data =
        \\##! Impl.
        \\## Returns its argument.
        \\export pure identity(value: Int) -> Int { value }
        \\## Returns its marker.
        \\export pure marker() -> Int { 42 }
        ,
    });
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    var env: std.process.Environ.Map = .init(arena);
    try env.put("XSH_MODULE_PATH", root);
    const path = try std.fs.path.join(arena, &.{ root, "main.xsh" });
    const cases = [_]struct { source: []const u8, code: []const u8 = "zxsh.unsupported", message: []const u8, note: ?[]const u8 = null }{
        .{
            .source =
            \\use implementation
            \\type Small = module {export pure identity(value: Int) -> Int}
            \\type Big = module {export pure identity(value: Int) -> Int, export pure marker() -> Int}
            \\let small: Small = implementation
            \\let big: Big = small
            ,
            .code = "check.type-mismatch",
            .message = "type mismatch",
            .note = "missing export `marker`",
        },
        .{
            .source =
            \\use implementation
            \\type Api = exact module {export pure zulu() -> Int, export pure marker() -> Bool, export pure alpha() -> Int}
            \\let api: Api = implementation
            ,
            .code = "check.type-mismatch",
            .message = "type mismatch",
            .note = "missing export `alpha`\nnote: mismatched export `marker`: its kind or signature differs from the contract\nnote: missing export `zulu`\nnote: unexpected export `identity`: the exact contract does not list it",
        },
    };
    for (cases) |case| {
        switch ((try zxsh.prepareScript(arena, testing.io, &env, path, case.source, .run)).prepared) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                try testing.expectEqualStrings(case.code, r.diagnostics[0].code);
                if (case.note) |note| try testing.expectEqualStrings(note, r.diagnostics[0].note orelse "");
                try testing.expectEqualStrings(case.message, r.diagnostics[0].message);
            },
        }
    }
    const widened =
        \\use implementation
        \\type Api = module {export pure identity(value: Any) -> Int}
        \\let api: Api = implementation
        \\print api.identity("bad")
    ;
    var program = switch ((try zxsh.prepareScript(arena, testing.io, &env, path, widened, .run)).prepared) {
        .program => |p| p.ir,
        .rejected => return error.TestUnexpectedResult,
    };
    const code = try arena.dupe(ir.Inst, program.code);
    program.code = code;
    for (code) |*inst| {
        if (inst.op != .any_require or inst.d != ir.schema_call_argument) continue;
        inst.b = inst.a;
        try expectRejected(arena, program, "bad Any requirement");
        break;
    } else return error.TestUnexpectedResult;
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const loaded =
        \\type Api = module {export pure identity(value: Any) -> Int}
        \\let api = module.load(p"implementation.xsh")?.require(Api)?
        \\print api.identity("bad")
    ;
    for ([_][]const u8{ widened, loaded }) |source| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = source });
        const ran = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "main.xsh" },
            .cwd = .{ .dir = tmp.dir },
            .environ_map = &env,
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = 3 }, ran.term);
        try testing.expect(std.mem.indexOf(u8, ran.stderr, "lowered call expected Int, found Str") != null);
    }
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "dynamic_return.xsh",
        .data =
        \\##! A dynamic return.
        \\## Returns a dynamic value.
        \\export pure give() -> Any { "text" }
        ,
    });
    const narrowed =
        \\use dynamic_return
        \\type Api = module {export pure give() -> Int}
        \\let api: Api = dynamic_return
    ;
    switch ((try zxsh.prepareScript(arena, testing.io, &env, path, narrowed, .run)).prepared) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| try testing.expectEqualStrings("check.dynamic-boundary", r.diagnostics[0].code),
    }
}

test "local bindings may share standard module names unless they hide a module read" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{
        "let path = 1\n",
        "for map in [1] {\n}\n",
        "proc f(path: Int) {\n}\n",
        "let map = {get: 1}\nlet value = map.get\n",
    }) |source| switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    };
    switch (try zxsh.prepare(arena, "t.xsh", "proc path() {\n}\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("check.standard-module-shadow", r.diagnostics[0].code);
            const at = r.source.position(r.diagnostics[0].span.start);
            try testing.expectEqual(@as(u32, 1), at.line);
            try testing.expectEqual(@as(u32, 1), at.column);
        },
    }
    switch (try zxsh.prepare(arena, "t.xsh", "let net = {request: 1}\nlet value = net.request\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            const diagnostic = r.diagnostics[0];
            try testing.expectEqualStrings("check.standard-module-shadow", diagnostic.code);
            try testing.expectEqualStrings("net.request", r.source.slice(diagnostic.span));
            try testing.expectEqualStrings("let net = {request: 1}", r.source.slice(diagnostic.secondary[0].span));
        },
    }
    switch (try zxsh.prepare(arena, "t.xsh", "let args = args\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 2), r.diagnostics.len);
            try testing.expectEqualStrings("check.duplicate-name", r.diagnostics[0].code);
            try testing.expectEqualStrings("check.standard-module-shadow", r.diagnostics[1].code);
        },
    }
}

test "a mutable empty local set takes its element type from later stores" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure gather(words: List[Str], branch: Bool) -> Str {
        \\  var seen = set.empty()
        \\  let before = seen
        \\  if branch and before.is_empty() { seen = seen.add("branch") }
        \\  for word in words { seen = seen.add(word) }
        \\  f"{before.len()} {seen.to_list().join(",")}"
        \\}
        \\proc replaced() -> Int {
        \\  var seen = set.empty()
        \\  seen = set.from([1, 2])
        \\  seen.len()
        \\}
        \\proc returned() -> Set[Str] {
        \\  var seen = set.empty()
        \\  seen
        \\}
        \\print ${gather(["one", "two", "one"], true)}
        \\print ${gather([], false)} ${replaced()} ${returned().len()}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("0 branch,one,two\n0  2 0\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try expectFirstCode(arena, "proc f() {\n  var seen = set.empty()\n  seen = seen.add(\"a\")\n  seen = seen.add(1)\n}\n", "check.type-mismatch");
    try expectFirstCode(arena, "proc f() {\n  var seen = set.empty()\n  seen = seen.add(1.5)\n}\n", "check.set-element-type");
    for ([_][]const u8{
        "proc f() { var seen = set.empty(); let copy = seen }\n",
        "proc f() -> Int { var seen = set.empty(); seen.len() }\n",
        "proc f() { let seen = set.empty() }\n",
        "var seen = set.empty()\n",
    }) |source| try expectFirstCode(arena, source, "check.local-inference");
    for ([_][]const u8{
        "pure f(x) -> Int { var seen = set.empty(); seen = seen.add(x); seen.len() }\nprint ${f(1)}\n",
    }) |source| try expectRefusedSource(arena, source);
}

test "membership in an empty local collection fixes its element type" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\proc distinct(words: List[Str]) -> List[Str] {
        \\  var values = []
        \\  for word in words { if word not in values { values = values.push(word) } }
        \\  values
        \\}
        \\proc seen_numbers() -> Int {
        \\  var seen = set.empty()
        \\  for number in [1, 2, 1] { if number not in seen { seen = seen.add(number) } }
        \\  seen.len()
        \\}
        \\print ${distinct(["b", "a", "b"]).join(",")} ${seen_numbers()}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("b,a 2\n", ran.stdout);
    try expectFirstCode(arena, "proc f() -> Int { var v = []; if 1 in v { return 1 }; v += [\"a\"]; v.len() }\n", "check.type-mismatch");
    try expectRefusedSource(arena, "proc f() -> Int { var v = []; if null in v { return 1 }; v += [\"a\"]; v.len() }\n");
}

test "Linux tty modes use native flag and character indexes" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let table: UnixTtyTable = unix.tty_table()
        \\let first: UnixTtyFlag = table.flags[0]
        \\let intr: UnixTtyChar = table.chars[0]
        \\assert first.name == "ignbrk" and first.mask == 1
        \\assert intr.name == "intr" and intr.sane == 3
        \\assert 4000000 in table.speeds
        \\let tty = unix.open_pty()?
        \\let prior = unix.tty_attrs(tty.replica)?
        \\let raw = unix.tty_mode(prior, "raw")?
        \\assert raw.raw and !raw.echo and !raw.crnl
        \\unix.set_tty_attrs({...raw, ispeed: 9600, ospeed: 19200}, tty.replica)?
        \\let changed = unix.tty_attrs(tty.replica)?
        \\assert changed.raw and changed.ispeed == 9600 and changed.ospeed == 19200
        \\let sane = unix.tty_mode(changed, "sane")?
        \\assert sane.echo and sane.crnl and !sane.raw
        \\assert sane.control_chars[intr.index] == intr.sane
        \\unix.close_fd(tty.replica)?
        \\unix.close_fd(tty.master)?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "records of different shapes compare unequal" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type A = {a: Int}
        \\type B = {a: Int, b: Int}
        \\type U = {a: UInt}
        \\let left = {a: 1}
        \\let right = {a: 1, b: 2}
        \\print (left == right)
        \\print (left != right)
        \\let named_left: A = {a: 1}
        \\let named_right: B = {a: 1, b: 2}
        \\print (named_left == named_right)
        \\print (named_left == {a: 1})
        \\let unsigned: U = {a: 1}
        \\print (unsigned == {a: 1})
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("false\ntrue\nfalse\ntrue\ntrue\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "inferred record spread copies the operand" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure f(x) { {...x} }
        \\print f({a: 1}).a
        \\print (f({a: 1}) == {a: 1})
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("1\ntrue\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "inferred record copy adds a field" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure add(x) { {...x, b: 2} }
        \\print add({a: 1}).b
        \\print (add({a: 1}) == {a: 1, b: 2})
        \\pure read(x) { let y = {...x, b: 2}
        \\ y.b }
        \\print read({a: 1})
        \\pure change(x) { {...x, b: "s"} }
        \\print change({a: 1, b: 2}).b
        \\pure change_read(x) { let y = {...x, b: "s"}
        \\ y.b }
        \\print change_read({a: 1, b: 2})
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("2\ntrue\n2\ns\ns\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "inferred record copies defer open override types" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Parsed = {code: List[Int], at: Int}
        \\pure same(value) { value }
        \\let start: Parsed = {code: [7], at: 4}
        \\pure reset(state, cond: Bool) { if cond { same({...state, code: []}) } else { state } }
        \\let cleared = reset(start, true)
        \\assert cleared.code.len() == 0
        \\assert cleared.at == 4
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
}

test "nested try recovery keeps nested Result success types" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let inner: Result[Int, Str] = Ok(3)
        \\pure wrapped(value: Result[Int, Str]) -> Result[Result[Int, Str]] { Ok(value) }
        \\match try { wrapped(inner)? } {
        \\  Ok(value) => {
        \\    assert value == inner
        \\    print "ok"
        \\  }
        \\  Err(_) => assert false
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("ok\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "inferred mixed Result failures use unknown success names" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source = "pure attempt(flag, value) {\n  if flag { return Err(\"stop\") }\n  if !flag { return Err(error.failure(\"structured\")) }\n  Ok(value)\n}\nlet result = attempt(true, 7)\n";
    switch (try zxsh.prepare(state.allocator(), "mixed-result.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
            try testing.expectEqualStrings("expected Result[<unknown>, Str], found Result[<unknown>, Error]", r.diagnostics[0].label);
        },
    }
}

test "typed direct stream collection reports only its producer contract" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source = "stream failing() [error] -> Stream[Int] { yield \"bad\".parse_int()? }\nlet result: Result[List[Int], Str] = try { failing() |> collect }\nmatch result { Ok(_) => print \"ok\"; Err(_) => print \"caught\" }\n";
    switch (try zxsh.prepare(state.allocator(), "typed-stream.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("compact.indexed-build", r.diagnostics[0].code);
        },
    }
}

test "UInt conversions preserve the first inferred domain and guard published values" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{
        "let good: UInt = 1\nlet x = if false { good } else { -1 }\n",
        "let good: UInt = 1\nlet x = match false { true => good, false => -1 }\n",
        "let good: UInt = 1\nfor x in [good, -1] { print $x }\n",
        "let base: Map[Str, UInt] = {a: 1}\nlet x = base.set(\"b\", -1)\n",
        "let base: Map[Str, List[UInt]] = {a: [1]}\nlet x = base.push(\"a\", -1)\n",
        "error Failure = Bad(counts: List[UInt])\nlet x = Failure.Bad(counts: [-1])\n",
    }) |source| {
        const ran = try runCounted(arena, source, &.{});
        try testing.expectEqual(@as(u8, 3), ran.status);
        try testing.expectEqualStrings("", ran.stdout);
        try testing.expect(std.mem.startsWith(u8, ran.stderr, "err[runtime.error]: value violates UInt constraint"));
    }
    const valid = try runCounted(arena,
        \\let good: UInt = 1
        \\let signed = if true { -1 } else { good }
        \\assert signed == -1
        \\assert [good, 2][1] == 2
        \\assert [-1, good][0] == -1
        \\let any: Any = "a"
        \\let mixed = [good, -1, any]
        \\assert mixed.len() == 3
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), valid.status);
}

test "enum UInt validation follows evaluation of all operands" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\enum Count { Counted(UInt, Int), Empty }
        \\defer { print "cleanup" }
        \\let x = Counted({ print "first"; -1 }, { print "second"; 2 })
        \\print "published"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("first\nsecond\ncleanup\n", ran.stdout);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "UInt") != null);
}

test "delegated UInt checks run only on pulled items and unwind both streams" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\stream raw() [io] -> Stream[Int] { defer { print "child" }; yield 1; yield -1 }
        \\stream checked() [io] -> Stream[UInt] { defer { print "parent" }; yield @raw() }
        \\
    ;
    const stopped = try runCounted(state.allocator(), source ++ "for x in checked() { print $x; break }\n", &.{});
    try testing.expectEqual(@as(u8, 0), stopped.status);
    try testing.expectEqualStrings("1\nchild\nparent\n", stopped.stdout);
    const drained = try runCounted(state.allocator(), source ++ "for x in checked() { print $x }\n", &.{});
    try testing.expectEqual(@as(u8, 3), drained.status);
    try testing.expectEqualStrings("1\nchild\nparent\n", drained.stdout);
    try testing.expect(std.mem.indexOf(u8, drained.stderr, "UInt") != null);
}

test "record UInt constraints survive value joins" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result_match = try runCounted(state.allocator(),
        \\type Signed = {result: Int, data: Bytes}
        \\type Unsigned = {result: UInt, data: Bytes}
        \\pure signed() -> Result[Signed, Str] { Ok({result: -1, data: b""}) }
        \\pure unsigned() -> Unsigned { {result: 0, data: b""} }
        \\let outcome = signed()
        \\let out = match outcome {
        \\  Err(_) => unsigned()
        \\  Ok(reply) => {result: reply.result, data: reply.data}
        \\}
        \\print $out.result
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), result_match.status);
    try testing.expect(std.mem.startsWith(u8, result_match.stderr, "err[runtime.error]: value violates UInt constraint in Record\n"));

    const scalar_match = try runCounted(state.allocator(),
        \\type Signed = {result: Int, data: Bytes}
        \\type Unsigned = {result: UInt, data: Bytes}
        \\let signed: Signed = {result: -1, data: b""}
        \\let unsigned: Unsigned = {result: 0, data: b""}
        \\let out = match false {
        \\  true => unsigned
        \\  false => signed
        \\}
        \\print $out.result
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), scalar_match.status);
    try testing.expect(std.mem.startsWith(u8, scalar_match.stderr, "err[runtime.error]: value violates UInt constraint in Record\n"));

    const conditional = try runCounted(state.allocator(),
        \\type Signed = {result: Int, data: Bytes}
        \\type Unsigned = {result: UInt, data: Bytes}
        \\let signed: Signed = {result: -1, data: b""}
        \\let unsigned: Unsigned = {result: 0, data: b""}
        \\let out = if false { unsigned } else { signed }
        \\print $out.result
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), conditional.status);
    try testing.expect(std.mem.startsWith(u8, conditional.stderr, "err[runtime.error]: value violates UInt constraint in Record\n"));

    const reversed = try runCounted(state.allocator(),
        \\type Signed = {result: Int, data: Bytes}
        \\type Unsigned = {result: UInt, data: Bytes}
        \\let signed: Signed = {result: -1, data: b""}
        \\let unsigned: Unsigned = {result: 0, data: b""}
        \\let out = if true { signed } else { unsigned }
        \\print $out.result
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), reversed.status);
    try testing.expectEqualStrings("-1\n", reversed.stdout);
    try testing.expectEqualStrings("", reversed.stderr);
}

test "inferred addition mixes List and NonEmpty operands" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure f(a, b) { a + b }
        \\let xs: NonEmpty[Int] = [1]
        \\let l: List[Int] = [2]
        \\print ${f(xs, l).len()}
        \\print ${f(l, xs).len()}
        \\print ${f(xs, xs).len()}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("2\n2\n2\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "maps of NonEmpty values can be read and pushed" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let a: Map[NonEmpty[Int]] = {x: [1]}
        \\print ${a["x"].len()}
        \\let b = a.push("x", 2)
        \\print ${b["x"].len()}
        \\let c = a.push("y", 5)
        \\print ${c["y"].len()}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("1\n2\n1\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "take counts only accepted rows and can stop inside flat-map" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\stream numbers() [io] -> Stream[Int] {
        \\  defer { print "closed" }
        \\  for n in range(5) { print f"pull {n}"; yield n }
        \\}
        \\proc amount() [io] -> Int { print "count"; return 3 }
        \\proc main() [io] {
        \\  let rows = numbers()
        \\    |> tee { |n| print f"seen {n}" }
        \\    |> where . % 2 == 0
        \\    |> flat-map { |n| [n, n + 10] }
        \\    |> tee { |v| print f"value {v}" }
        \\    |> take(amount())
        \\    |> collect()
        \\  print f"last {rows[2]}"
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("count\npull 0\nseen 0\nvalue 0\nvalue 10\npull 1\nseen 1\npull 2\nseen 2\nvalue 2\nclosed\nlast 2\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "drop and enumerate retain mapped values before a bounded take" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\stream numbers() [io] -> Stream[Int] {
        \\  defer { print "closed" }
        \\  for n in range(5) { print f"pull {n}"; yield n }
        \\}
        \\proc main() [io] {
        \\  let kept = numbers() |> map { |i| i + 1 } |> drop(1) |> take(1) |> collect()
        \\  print f"kept {kept[0]}"
        \\  let tagged = numbers() |> map { |i| i + 2 } |> enumerate |> take(2) |> collect()
        \\  print f"tagged {tagged[1].index}:{tagged[1].value}"
        \\  let empty = numbers() |> tee { |i| print bad } |> take(0)
        \\  print ${empty.len()}
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("pull 0\npull 1\nclosed\nkept 2\npull 0\npull 1\nclosed\ntagged 1:3\n0\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "a loop break closes a producer before the next tee observation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\stream numbers() [io] -> Stream[Int] {
        \\  defer { print "closed" }
        \\  for n in range(5) { print f"pull {n}"; yield n }
        \\}
        \\proc main() [io] {
        \\  for i in numbers() |> tee { |n| print f"seen {n}" } |> where . % 2 == 0 {
        \\    print f"keep {i}"
        \\    if i == 2 { break }
        \\  }
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("pull 0\nseen 0\nkeep 0\npull 1\nseen 1\npull 2\nseen 2\nkeep 2\nclosed\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "take accepts UInt limits on lists and streams" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure prefix(items: List[Int], limit: UInt) -> List[Int] {
        \\  items |> take(limit)
        \\}
        \\assert prefix([4, 5, 6], 2) == [4, 5]
        \\assert prefix([4], 0) == []
        \\assert prefix([4], 10) == [4]
        \\stream rows() [] -> Stream[Int] { yield 1; yield 2 }
        \\let n: UInt = 1
        \\let head = rows() |> take(n) |> collect()
        \\assert head == [1]
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "inferred addition accepts UInt operands" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure f(a, b) { a + b }
        \\let x: UInt = 3
        \\let y: UInt = 4
        \\print ${f(x, y)}
        \\print ${f(x, 4)}
        \\print ${f(3, y)}
        \\let r: UInt = f(x, y)
        \\print ${r}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("7\n7\n7\n7\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "inferred multiplication and remainder accept numeric operand pairs" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure m(a, b) { a * b }
        \\pure r(a, b) { a % b }
        \\let x: UInt = 3
        \\let y: UInt = 4
        \\print ${m(3, y)}
        \\print ${m(x, 4)}
        \\print ${m(1.5, 2.0)}
        \\print ${r(7, 2)}
        \\print ${r(x, 2)}
        \\let d: Duration = 2s
        \\print ${m(d, 3)}
        \\print ${m(3, d)}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("12\n12\n3\n1\n1\n6s\n6s\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "conditional Err payloads preserve the selected family and message" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try zxsh.prepare(arena, "conditional-error.xsh",
        \\error Read = Missing | Invalid
        \\pure missing() -> Read { .Missing("missing") }
        \\pure invalid(message: Str) -> Read { .Invalid(message) }
        \\pure read(absent: Bool) -> Result[Int] {
        \\  Err(if absent { missing() } else { invalid("invalid") })
        \\}
        \\pure parse(input: Str?) -> Result[Int] {
        \\  Err(if let text = input { Read.Invalid(text) } else { missing() })
        \\}
        \\let saved = read(true)
        \\assert read(false) is Err(Read.Invalid)
        \\assert saved is Err(Read.Missing)
        \\if let Err(failure) = saved { assert failure.message == "missing" } else { assert false }
        \\assert parse(null) is Err(Read.Missing)
        \\assert parse("invalid") is Err(Read.Invalid)
        \\
    , .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    try expectDiagnostic(arena,
        \\error Read = Missing
        \\pure bad(b: Bool) -> Result[Int] {
        \\  Err(if b { Read.Missing("missing") } else { 2 })
        \\}
        \\
    , "check.type-mismatch");
    try expectDiagnostic(arena,
        \\error Left = Oops
        \\error Right = Oops
        \\pure bad(b: Bool) -> Result[Int, Left] {
        \\  Err(if b { Left.Oops("a") } else { Right.Oops("b") })
        \\}
        \\
    , "check.type-mismatch");
}

test "empty sets use the fallback payload or the other branch's set type" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure choose(take: Bool, labels: Set[Str]?) -> Set[Str] {
        \\  let items = labels ?? set.from([])
        \\  let picked = if take { items } else { set.from([]) }
        \\  picked
        \\}
        \\assert choose(false, set.from(["a"])).is_empty()
        \\assert choose(true, null).is_empty()
        \\assert "a" in choose(true, set.from(["a"]))
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectDiagnostic(arena,
        \\pure bad(labels: Set[Str]?) -> Set[Str] { labels ?? set.from([2]) }
        \\
    , "check.type-mismatch");
}

test "inferred returns join nominal error families to Error" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error A = One()
        \\error B = Two()
        \\pure pick(n: Int) { return Err(A.One()) when n == 1; return Err(B.Two()) when n == 2; Ok(3) }
        \\match pick(1) { Ok(v) => print $v
        \\  Err(e) => print "err" }
        \\match pick(2) { Ok(v) => print $v
        \\  Err(e) => print "err" }
        \\match pick(3) { Ok(v) => print $v
        \\  Err(e) => print "err" }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("err\nerr\n3\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "record spreads preserve runtime fields outside the operand type" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Options = {flags: Str}
        \\let left: Record = {flags: "left", keep: "old"}
        \\let right: Record = {flags: "right", keep: "new"}
        \\let result: Record = {...left.require(Options)?, ...right.require(Options)?, flags: "final"}
        \\print result.keys().join(",")
        \\print result.keep.require(Str)?
        \\print result.flags.require(Str)?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("flags,keep\nnew\nfinal\n", ran.stdout);
}

test "contextual record spreads accept nullable replacements in if let arms" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Row = {source: Int?, order: Str?}
        \\pure replace(record: Row) -> Row {
        \\  if let value = record.source { {...record, order: f"{value}"} } else { {...record, order: null} }
        \\}
        \\assert replace({source: 7, order: null}).order == "7"
        \\assert replace({source: null, order: "stale"}).order == null
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "list indexing constrains the inferred payload of a nullable local" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure minimum(items: List[Int]) -> Int? {
        \\  var selected = null
        \\  for index in range(items.len()) {
        \\    if let previous = selected {
        \\      if items[index] < items[previous] { selected = index }
        \\    } else { selected = index }
        \\  }
        \\  selected
        \\}
        \\assert minimum([9, 4, 1, 5]) == 2
        \\assert minimum([]) == null
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "later requirements fix the type of an unresolved local" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure widened(flag: Bool, plain: Path, relative: RelPath) -> Str {
        \\  var selected = null
        \\  if flag { selected = relative } else { selected = plain }
        \\  selected?.display() ?? ""
        \\}
        \\pure ascending(samples: List[Int]) -> Bool {
        \\  var previous = null
        \\  for sample in samples {
        \\    if previous != null and sample <= (previous ?? sample) { return false }
        \\    previous = sample
        \\  }
        \\  true
        \\}
        \\pure first_or(samples: List[Int]) -> Int {
        \\  var previous = null
        \\  for sample in samples {
        \\    if previous != null { return previous ?? -1 }
        \\    previous = sample
        \\  }
        \\  -1
        \\}
        \\pure scaled() -> Int {
        \\  var digits = []
        \\  var carry = 3
        \\  digits += [2]
        \\  for i in range(digits.len()) { carry += digits[i] * 256 }
        \\  carry
        \\}
        \\print ${widened(true, p"plain", "relative")} ${widened(false, p"plain", "relative")}
        \\print ${ascending([1, 2])} ${ascending([2, 2])} ${first_or([7, 8])} ${scaled()}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("relative plain\ntrue false 7 515\n", ran.stdout);
    for ([_][]const u8{
        "pure f(u: UInt) { var s = null; let x = s ?? 4; s = u; x }\n",
        "pure f(plain: Path, relative: RelPath) { var s = null; s = relative; let a: RelPath? = s; s = plain; a }\n",
        "pure f() { var s = null; let x = s ?? p\"a\"; x }\n",
        "pure f() { var s = null; let x = s ?? 4; let u: UInt? = s; x }\n",
        "pure f() { var d = []; var c = 0; for i in range(d.len()) { c += d[i] * 2 }; let u: List[UInt] = d; u.len() }\n",
        "pure f(u: UInt) { var s: Set[Int] = set.empty(); s = s.add(u); s.len() }\n",
        "pure f(u: UInt) { var s = set.empty(); s = s.add(1); s = s.add(u); s.len() }\n",
    }) |source| try expectRefusedSource(arena, source);
}

test "block margins skip nested interpolation source and preserve Unicode blank lines" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\let nested = f"""
        \\  {if true {
        \\    r"""first
        \\second"""
        \\} else { "other" }}
        \\  last
        \\  """
        \\assert nested == "first\nsecond\nlast"
    ++ "\nlet blank = \"\"\"\r\n  top\r\n\u{a0}\r\n  end\r\n  \"\"\"\n" ++
        \\assert blank == "top\r\n\u{a0}\r\nend"
        \\let name = "demo"
        \\print """
        \\  hello $name
        \\  {literal}
        \\  """
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqualStrings("hello demo\n{literal}\n", ran.stdout);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectFirstCode(arena, "let x = f\"\"\"\n  {1}\n bad\n  \"\"\"\n", "parse.block-string-margin");
}

test "triple quoted bytes preserve layout and use byte escapes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\let xs = [b"""abc"""]
        \\let d = b"""abc"""
        \\assert xs[0] == d and d == b"abc"
        \\let kept = b"""
        \\  foo
        \\ x
        \\  """
        \\assert kept == b"\n  foo\n x\n  "
        \\assert b"""á\0\"\\\xff\t\r\n$""" == b"á\0\"\\\xff\t\r\n$"
        \\assert b"""""" == b""
        \\assert b"""{"a": "x\\\"y"}""" == b"{\"a\": \"x\\\"y\"}"
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    for ([_][]const u8{ "\\$", "\\q", "\\xfg", "\\x+1", "\\x0", "\\x" }) |escape| {
        const source = try std.fmt.allocPrint(arena, "let x = b\"\"\"{s}\"\"\"", .{escape});
        try expectFirstCode(arena, source, "lex.invalid-escape");
    }
    try expectFirstCode(arena, "let x = b\"\"\"\\u{41}\"\"\"", "lex.invalid-bytes-escape");
    try expectFirstCode(arena, "let x = b\"\"\"open\"\"", "lex.unterminated-bytes");
}

test "indexed map stores retain record fields across replacement and snapshots" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\type Piece = {text: Str}
        \\var members: Map[Str] = {}
        \\let name = f"name{1}"
        \\let value: Piece = {text: f"answer{42}"}
        \\members[name] = value.text
        \\let snapshot = members
        \\for n in [2, 3] {
        \\  let replacement: Piece = {text: f"answer{n}"}
        \\  members[name] = replacement.text
        \\}
        \\assert members.len() == 1
        \\assert (members.get(name) ?? "") == "answer3"
        \\assert (snapshot.get(name) ?? "") == "answer42"
    ;
    const program = try zxsh.prepare(state.allocator(), "map.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "triple quoted paths keep exact layout and interpolate in command words" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\let root = p"top"
        \\let name: Path = fp"""{root}/line
        \\name"""
        \\assert name == "top/line\nname"
        \\let kept = fp"""
        \\  {"abc"}
        \\ x
        \\  """
        \\assert kept == "\n  abc\n x\n  "
        \\assert p"""line
        \\name""" == "line\nname"
        \\let text = run.text printf "%s" fp"""{
        \\  root
        \\}/{{x}}\n{2}"""
        \\assert text == "top/{x}\n2"
        \\assert fp"""abc""" == "abc"
    , &.{.{ "PATH", "/usr/bin:/bin" }});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectFirstCode(arena, "let x = fp\"\"\"abc\"\"", "lex.unterminated-path-fmt-string");
    try expectFirstCode(arena, "run printf fp\"\"\"abc\\", "lex.unterminated-path-fmt-string");
    try expectFirstCode(arena, "let x = fp\"\"\"line\n{}\"\"\"", "parse.fmt-empty-interpolation");
    try expectFirstCode(arena, "let x = fp\"\"\"{name\"\"\"", "parse.unterminated-interpolation");
    try expectFirstCode(arena, "let x = fp\"\"\"\\xFF\"\"\"", "lex.invalid-string");
    try expectFirstCode(arena, "let x = p\"\"\"${name}\"\"\"", "parse.path-string-interpolation");
}

test "a rejected literal, sigil or operator is named by its form" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { source: []const u8, message: []const u8, code: []const u8 = "zxsh.unsupported" }{
        .{ .source = "run printf g\"*.txt\"\n", .code = "check.argv-conversion", .message = "value of type `List[Path]` cannot be a command argument" },
        .{ .source = "pure expand() -> List[Path] { g\"*.zig\" }\n", .code = "check.pure-effect", .message = "glob expansion is not allowed in pure functions" },
        .{ .source = "let s = rx\"\"\"(?i)a{100001}\"\"\"\n", .message = "this regex pattern is not supported by zxsh yet" },
        .{ .source = "let r = rx\"(?i)a{100001}\"\n", .message = "this regex pattern is not supported by zxsh yet" },
        .{ .source = "cli main(delay: List[Duration] = [1s]) {}\n", .message = "this cli parameter type is not supported by zxsh yet" },
        .{ .source = "let equal = rx\"a\" == rx\"b\"\n", .message = "regex equality is not supported by zxsh yet" },
        .{ .source = "let d = b\"\"\"\\u{41}\"\"\"\n", .code = "lex.invalid-bytes-escape", .message = "unicode escapes are not valid in bytes literals" },
        .{ .source = "let a = @args\n", .message = "this `@` expression is not supported by zxsh yet" },
        .{ .source = "let a = 1\nlet b = a as Int\n", .code = "check.conversion", .message = "no conversion from Int to Int" },
        .{ .source = "let a = 1\nlet b = a |> f\n", .message = "the `|>` operator is not supported by zxsh yet" },
        .{ .source = "let a = [1] | [2]\n", .message = "`|` requires two sets, not List[Int]", .code = "check.set-operator" },
        .{ .source = "let a = [1] & [2]\n", .message = "`&` requires two sets, not List[Int]", .code = "check.set-operator" },
        .{ .source = "let a = [1]\nlet b = a[0](42)\n", .message = "calling an indexed value is not supported by zxsh yet" },
        .{ .source = "pure f() -> Int { 1 }\nlet a = [f, 1]\n", .message = "a function used as a value is not supported by zxsh yet" },
        .{ .source = "let a = [1]\nlet b = a?[0..1]\n", .code = "check.null-safe-index", .message = "guarded indexing requires a checked Optional or Result receiver" },
        .{ .source = "let a = {a: 1, key: key for key in [1]}\n", .message = "map comprehensions with earlier entries is not supported by zxsh yet" },
        .{ .source = "let a = 1\n  |> sum()\n", .message = "the `|>` operator is not supported by zxsh yet" },
    };
    for (cases) |case| {
        switch (try zxsh.prepare(arena, "t.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings(case.code, r.diagnostics[0].code);
                try testing.expectEqualStrings(case.message, r.diagnostics[0].message);
            },
        }
    }
}

test "run completion options diagnose the effect once at their operand" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const cases = [_]struct { run: []const u8, at: []const u8, subject: []const u8 }{
        .{ .run = "run.status --accept=[1] false", .at = "[1]", .subject = "explicit process completion validation" },
        .{ .run = "spawn run --accept=[0] true", .at = "[0]", .subject = "explicit process completion validation" },
        .{ .run = "run.status --timeout=10ms true", .at = "10ms", .subject = "a status form's process timeout" },
        .{ .run = "run.status cat < missing", .at = "< missing", .subject = "a status form's redirection" },
    };
    for (cases) |case| {
        const source = try std.fmt.allocPrint(state.allocator(), "proc f() [process] {{\n  let _ = {s}\n}}\n", .{case.run});
        switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                const d = r.diagnostics[0];
                try testing.expectEqualStrings("check.effect-violation", d.code);
                try testing.expectEqualStrings(case.at, r.source.slice(d.span));
                const message = try std.fmt.allocPrint(state.allocator(), "{s} requires the `error` effect", .{case.subject});
                try testing.expectEqualStrings(message, d.message);
            },
        }
    }
}

test "try run status accepts completion options but rejects plain status" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\let accepted = try run.status --accept=[0,3] /bin/sh -c "exit 3"
        \\let rejected = try run.status --accept=[0] /bin/sh -c "exit 3"
        \\let timed_out = try run.status --timeout=10ms /bin/sleep 1
        \\let bad_input = try run.status /bin/cat < /nonexistent-z5-file
        \\print (accepted is Ok(_)) (rejected is Err(_)) (timed_out is Err(_)) (bad_input is Err(_))
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("true true true true\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
    switch (try zxsh.prepare(arena, "t.xsh", "let status = try run.status /bin/true\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.try-result", r.diagnostics[0].code);
        },
    }
}

test "an explicit status timeout propagates before the enclosing within deadline" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let result = within 2s {
        \\  let s = run.status --timeout=10ms /bin/sleep 1
        \\  print "continued"
        \\  4
        \\}
        \\print (result is Err(_))
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expect(std.mem.startsWith(u8, ran.stderr, "err: timeout: process timed out\n"));
}

test "run.bytes and run --timeout= prepare, and a refused part of run.bytes names the run" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{
        "let out = run.bytes printf hi\nprint \"${out.len()}\"\n",
        "let out = run.bytes --timeout=1s printf hi\n",
        "run --timeout=200ms true\n",
        "let limit = 1s\nrun --timeout=limit true\n",
        "let out = run.bytes cat < input\n",
        "let out = run.bytes --accept=[1] false\n",
        "let text = run.text printf hi ?\nlet status = run.status --accept=[0, 1] false 2> err.txt\nlet both = run.capture --text cat < in.txt\nlet plain = run true\nprint \"${text} ${status.exited_with(1)} ${both.stdout} ${plain.ok}\"\n",
        "run --accept=[3] sh -c \"exit 3\" > out.txt\n",
        "let out = run.bytes FOO=bar printenv FOO\n",
        "let out = run.bytes FOO= printenv FOO\n",
        "run PATH=bin LC_ALL=C true\n",
        "let argv = [\"echo\"]\nlet out = run.bytes @argv\n",
    }) |source| switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    };
    const cases = [_]struct { source: []const u8, message: []const u8, code: []const u8 = "zxsh.unsupported" }{
        .{ .source = "let direct = [[7]].get(0)\nprint direct?[0]\n", .message = "`?` after a command is not supported by zxsh yet" },
        .{ .source = "let out = run.bytes cat 2>&1\n", .message = "`run` is not supported by zxsh yet" },
        .{ .source = "let out = run.bytes --timeout=$limit true\n", .message = "`run` is not supported by zxsh yet" },
        .{ .source = "let out = run.bytes\n", .message = "expected command argument", .code = "parse.expected-command-arg" },
        .{ .source = "let out = run.bytes --accept=$codes false\n", .message = "`run` is not supported by zxsh yet" },
        .{ .source = "let out = run.bytes --timeout=1s --cpumax=$limit true\n", .message = "`run` is not supported by zxsh yet" },
        .{ .source = "run --timeout=$limit true\n", .message = "this `--timeout` value is not supported by zxsh yet" },
        .{ .source = "run --timeout=1s --timeout=2s true\n", .code = "parse.run-option", .message = "duplicate `--timeout` option" },
        .{ .source = "run --timeout=1s\n", .message = "expected command argument", .code = "parse.expected-command-arg" },
    };
    for (cases) |case| {
        switch (try zxsh.prepare(arena, "t.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings(case.code, r.diagnostics[0].code);
                try testing.expectEqualStrings(case.message, r.diagnostics[0].message);
            },
        }
    }
}

test "Linux set_resuid and set_resgid honor null and reject the sentinel" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let before = unix.id()?
        \\unix.set_resuid(real: null, effective: null, saved: null)?
        \\unix.set_resgid(real: null, effective: null, saved: null)?
        \\test.error_kind(unix.set_resuid(real: 4294967295, effective: null, saved: null), "unix-set-resuid")?
        \\test.error_kind(unix.set_resgid(real: null, effective: -1, saved: null), "unix-set-resgid")?
        \\assert unix.id()? == before
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux uptime reads the zero-sized procfs file" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let before = p"/proc/uptime".read_text()?.words()[0].split(".")[0] as Int
        \\let uptime = unix.uptime_seconds()?
        \\let after = p"/proc/uptime".read_text()?.words()[0].split(".")[0] as Int
        \\assert before <= uptime and uptime <= after
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "unix kill_process_group validates its target and tolerates a missing group" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\assert unix.kill_process_group(999999, "EXIT") is Ok(_)
        \\assert unix.kill_process_group(999999, " EXIT ") is Ok(_)
        \\test.error_kind(unix.kill_process_group(0, "TERM"), "pid-range")?
        \\test.error_kind(unix.kill_process_group(2147483648, "TERM"), "pid-range")?
        \\test.error_kind(unix.kill_process_group(999999, "NOT_A_SIGNAL"), "invalid-signal")?
        \\test.error_kind(unix.kill_process_group(0, ""), "invalid-signal")?
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "unix fake logs the original process group and signal without host pid conversion" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test fake_group { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let log = fp"{dir}/calls"
        \\  test.unix_fake(ctx, {log: log})
        \\  test.error_kind(unix.kill_process_group(0, ""), "pid-range")?
        \\  unix.kill_process_group(2147483648, " TERM ")?
        \\  let text = log.read_text()?
        \\  assert "kill_process_group" in text
        \\  assert "2147483648" in text
        \\  assert " TERM " in text
        \\}
        \\
    , root, .zero);
    try testing.expectEqual(@as(usize, 1), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
}

test "Linux run validates arguments and puts a quota on the child" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const allocator = state.allocator();
    const invalid = try runCounted(allocator,
        \\proc limit() [io] -> Int { print "cpu"; return 0 }
        \\proc target() [io] -> Str { print "target"; return "true" }
        \\run.capture --text --cpumax=limit() ${target()}
    , &.{});
    try testing.expectEqual(@as(u8, 3), invalid.status);
    try testing.expectEqualStrings("cpu\n", invalid.stdout);
    try testing.expect(std.mem.indexOf(u8, invalid.stderr, "cpu_max must be positive") != null);

    const empty = try runCounted(allocator,
        \\proc target() [io] -> List[Str] { print "target"; return [] }
        \\proc later() [io] -> Str { print "later"; return "late" }
        \\run.capture --text --cpumax=100 @(target()) ${later()}
    , &.{});
    try testing.expectEqual(@as(u8, 3), empty.status);
    try testing.expectEqualStrings("target\n", empty.stdout);
    try testing.expect(std.mem.indexOf(u8, empty.stderr, "spliced command is empty") != null);

    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", allocator);
    const valid = try runCounted(allocator,
        \\let quota = run.capture --text --cpumax=50 /bin/sh -c "cat \"\$XSH_CGROUP_ROOT\"/xsh-run-*/cpu.max; grep -x \"\$\$\" \"\$XSH_CGROUP_ROOT\"/xsh-run-*/cgroup.procs >/dev/null"
        \\assert quota.status.ok
        \\assert quota.stdout == "50000 100000\n"
    , &.{.{ "XSH_CGROUP_ROOT", root }});
    try testing.expectEqualStrings("", valid.stderr);
    try testing.expectEqual(@as(u8, 0), valid.status);
    var entries = tmp.dir.iterate();
    try testing.expectEqual(null, try entries.next(testing.io));
}

test "run.stream --text prepares, and a refused part of it names the run" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{
        "let rows = run.stream --text printf hi ?\nfor row in rows { print $row }\n",
        "let rows = run.stream --text printf hi\nfor row in rows { print $row }\n",
        "proc count() -> Result[Int] {\n  let rows = run.stream --text printf hi\n  var n = 0\n  for row in rows { n = n + 1 }\n  return Ok(n)\n}\n",
        "let rows = run.stream --bytes printf hi\nfor chunk in rows { print ${chunk.len()} }\n",
        "let rows = run.stream --bytes --timeout=1s printf hi\n",
        "let rows = run.stream --bytes --accept=[0] printf hi\n",
        "let rows = run.stream --text --timeout=1s printf hi\n",
        "let rows = run.stream --text --cpumax=1 printf hi\n",
        "let rows = run.stream --text FOO=bar printenv FOO\n",
        "let rows = run.stream --text printf hi |> take(1) |> collect()\n",
    }) |source| switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    };
    const cases = [_]struct {
        source: []const u8,
        code: []const u8 = "zxsh.unsupported",
        message: []const u8 = "`run` is not supported by zxsh yet",
    }{
        .{ .source = "let rows = run.stream --text FOO=@vars printenv FOO\n" },
        .{ .source = "let rows = run.stream --text\n", .code = "parse.expected-command-arg", .message = "expected command argument" },
    };
    for (cases) |case| {
        switch (try zxsh.prepare(arena, "t.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings(case.code, r.diagnostics[0].code);
                try testing.expectEqualStrings(case.message, r.diagnostics[0].message);
            },
        }
    }
}

test "prefix not names the negated operand without cascading diagnostics" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "if not ready() and enabled { print 1 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("parse.not-prefix", r.diagnostics[0].code);
            try testing.expectEqualStrings("`not` is not a prefix operator; negate with `!ready()`", r.diagnostics[0].message);
            try testing.expectEqualStrings("write `!ready()`", r.diagnostics[0].help.?);
        },
    }
}

test "a stray closing brace is reported once per brace and parsing continues" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    switch (try zxsh.prepare(arena, "t.xsh", "print \"a\"\n}\n}\nlet = 1\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 3), r.diagnostics.len);
            try testing.expectEqualStrings("parse.expected-expression", r.diagnostics[0].code);
            try testing.expectEqualStrings("parse.expected-expression", r.diagnostics[1].code);
            try testing.expectEqualStrings("parse.expected-ident", r.diagnostics[2].code);
        },
    }
}

const empty_env: std.process.Environ.Map = .{ .array_hash_map = .empty, .allocator = testing.failing_allocator };

const hand_types = @as([ir.Type.builtin_count]ir.types.Desc, @splat(.scalar)) ++ [_]ir.types.Desc{.{ .list = .str }};
const list_str: ir.Type = @enumFromInt(ir.Type.builtin_count);

/// A hand-built entry function over the given slots and code, with the
/// argument global and one span covering the whole source.
fn entryProgram(arena: std.mem.Allocator, slots: []const ir.Type, code: []const ir.Inst, ints: []const i64) !ir.Program {
    const function = try arena.create(ir.Function);
    function.* = .{ .name = "<script>", .kind = .entry, .params = 0, .ret = .unit, .slots = .{ .start = 0, .len = @intCast(slots.len) }, .code = .{ .start = 0, .len = @intCast(code.len) } };
    return .{
        .types = &hand_types,
        .functions = @as(*[1]ir.Function, @ptrCast(function)),
        .code = code,
        .slot_types = slots,
        .global_types = &.{list_str},
        .global_names = &.{"args"},
        .ints = ints,
        .strings = &.{},
        .extra = &.{},
        .captures = &.{},
        .spans = &.{.{ .start = 0, .end = 1 }},
        .assertions = &.{},
    };
}

/// Verifies and runs `p`, returning its exit status and stderr.
fn execute(arena: std.mem.Allocator, p: ir.Program) !struct { u8, []const u8 } {
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, p));
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", "x\n"),
    }, p);
    return .{ status, err.written() };
}

test "a verified list_get with an index outside the list fails when it runs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_]i64{ -1, 0, std.math.maxInt(i64) }) |index| {
        const p = try entryProgram(arena, &.{ list_str, .int, .str }, &.{
            .{ .op = .load_global, .a = 0, .b = 0, .span = 0 },
            .{ .op = .const_int, .a = 1, .b = 0 },
            .{ .op = .list_get, .a = 2, .b = 0, .c = 1, .span = 0 },
            .{ .op = .halt, .a = ir.none },
        }, &.{index});
        const status, const stderr = try execute(arena, p);
        try testing.expectEqual(@as(u8, 3), status);
        try testing.expect(std.mem.indexOf(u8, stderr, "index-out-of-bounds") != null);
    }
}

test "path writes set exact mode and reject invalid mode before truncating" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "file", .data = "before" });
    const root = try tmp.dir.realPathFileAlloc(testing.io, "file", arena);
    const source = try std.fmt.allocPrint(arena,
        "proc write_mode(file: Path, mode: Int) [fs, error] {{ file.write(data: \"after\", mode: mode)? }}\nwrite_mode(Path(\"{s}\"), 0o640)\n",
        .{root},
    );
    const program = try prepared(arena, source);
    const status, const stderr = try execute(arena, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("", stderr);
    const written = try tmp.dir.readFileAlloc(testing.io, "file", arena, .unlimited);
    try testing.expectEqualStrings("after", written);
    const written_stat = try tmp.dir.statFile(testing.io, "file", .{});
    try testing.expectEqual(@as(std.posix.mode_t, 0o640), written_stat.permissions.toMode() & 0o7777);

    const invalid_source = try std.fmt.allocPrint(arena,
        "proc write_mode(file: Path, mode: Int) [fs, error] {{ file.write(\"truncated\", mode: mode)? }}\nwrite_mode(Path(\"{s}\"), 0o10000)\n",
        .{root},
    );
    const invalid_program = try prepared(arena, invalid_source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const invalid_status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", invalid_source),
    }, invalid_program);
    const invalid_stderr = err.written();
    try testing.expectEqual(@as(u8, 3), invalid_status);
    try testing.expect(std.mem.indexOf(u8, invalid_stderr, "fs-chmod: ") != null);
    try testing.expect(std.mem.indexOf(u8, invalid_stderr, "mode is out of range") != null);
    const preserved = try tmp.dir.readFileAlloc(testing.io, "file", arena, .unlimited);
    try testing.expectEqualStrings("after", preserved);
    const preserved_stat = try tmp.dir.statFile(testing.io, "file", .{});
    try testing.expectEqual(@as(std.posix.mode_t, 0o640), preserved_stat.permissions.toMode() & 0o7777);
}

test "a verified inc of the largest Int fails with overflow when it runs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try entryProgram(arena, &.{.int}, &.{
        .{ .op = .const_int, .a = 0, .b = 0 },
        .{ .op = .inc, .a = 0, .b = 0, .span = 0 },
        .{ .op = .halt, .a = ir.none },
    }, &.{std.math.maxInt(i64)});
    const status, const stderr = try execute(arena, p);
    try testing.expectEqual(@as(u8, 3), status);
    try testing.expect(std.mem.indexOf(u8, stderr, "integer overflow") != null);
}

test "the verifier refuses a function that accesses a global it does not capture" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\let greeting = "hi"
        \\proc show() {
        \\  print $greeting
        \\}
        \\show()
        \\
    );
    var functions = try arena.dupe(ir.Function, p.functions);
    functions[1].captures.len = 0;
    var mutated = p;
    mutated.functions = functions;
    try expectRejected(arena, mutated, "does not capture");
}

test "closed proc values preserve their signatures at invocation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Callback = proc(value: Int) [] -> Int
        \\proc add(value: Int) [] -> Int { value + 1 }
        \\proc invoke(cb: Callback, value: Int) [] -> Int { cb(value) }
        \\print ${invoke(add, 2)}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("3\n", ran.stdout);
}

test "optional closed proc values preserve aliases and named calls" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Callback = proc(value: Int) [] -> Int
        \\proc add(value: Int) [] -> Int { value + 1 }
        \\proc apply(action: Callback?, value: Int) [] -> Int? { if action != null { action(value: value) } else { null } }
        \\let alias: Callback = add
        \\let maybe: Callback? = alias
        \\assert apply(null, 4) == null
        \\assert apply(maybe, 2) == 3
        \\assert apply(add, 4) == 5
        \\print "ok"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("ok\n", ran.stdout);
}

test "closed proc contracts reject incompatible labels types and effects" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const sources = [_][]const u8{
        "type Callback = proc(value: Int) [] -> Int\nproc add(other: Int) [] -> Int { other }\nlet x: Callback = add\n",
        "type Callback = proc(value: Int) [] -> Int\nproc add(value: Str) [] -> Int { 1 }\nlet x: Callback = add\n",
        "type Callback = proc(value: Int) [] -> Int\nproc add(value: Int) [io] -> Int { print $value; value }\nlet x: Callback = add\n",
        "type Callback = proc(value: Int) [] -> Int\nproc add(value: Int) [] -> Str { \"x\" }\nlet x: Callback = add\n",
    };
    for (sources) |source| {
        const result = try zxsh.prepare(state.allocator(), "t.xsh", source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqualStrings("check.callable-mismatch", result.rejected.diagnostics[0].code);
    }
}

test "finite generic callable lists check every target and reject unsupported indexes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const incompatible = try zxsh.prepare(state.allocator(), "t.xsh",
        \\pure first(value) { value.parent() }
        \\pure second(value) { value + 1 }
        \\let handlers = [first, second]
        \\print handlers[1](2)
        \\
    , .run);
    try testing.expect(incompatible == .rejected);
    const different_guards = try zxsh.prepare(state.allocator(), "t.xsh",
        \\pure first(value, other) -> Str { if value == null { "x" } else { f"{other}" } }
        \\pure second(value, other) -> Str { if value != null { "x" } else { f"{other}" } }
        \\let handlers = [first, second]
        \\print handlers[0](3, "yes")
        \\
    , .run);
    try testing.expect(different_guards == .rejected);
    const guarded_identity = try zxsh.prepare(state.allocator(), "t.xsh",
        \\pure first(value) { value }
        \\pure second(value) { if value == null { value } else { value } }
        \\let handlers = [first, second]
        \\print handlers[0](3)
        \\
    , .run);
    try testing.expect(guarded_identity == .rejected);
    const dynamic = try zxsh.prepare(state.allocator(), "t.xsh",
        \\pure first(value) { value }
        \\pure second(value) { value }
        \\let handlers = [first, second]
        \\let index = 0
        \\print handlers[index](missing())
        \\
    , .run);
    try testing.expect(dynamic == .rejected);
    const unresolved = for (dynamic.rejected.diagnostics) |diagnostic| {
        if (std.mem.eql(u8, diagnostic.code, "check.unresolved-call")) break true;
    } else false;
    try testing.expect(unresolved);
}

test "bare generic names in choice blocks are rejected before effects" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const sources = [_][]const u8{
        \\pure first(value) { value }
        \\pure second(value) { value }
        \\proc select() [io] -> Bool { print "select"; false }
        \\proc argument() [io] -> Str { print "argument"; "ok" }
        \\let chosen = if select() { first } else { second }
        \\print ${chosen(argument())}
        \\
        ,
        \\pure first(value) { value }
        \\pure second(value) { value }
        \\let chosen = if true { first } else { (second) }
        \\print ${chosen(3)}
        \\
        ,
    };
    for (sources) |source| {
        // Pinned XSH reports check.command-pure and does not run either proc.
        const result = try zxsh.prepare(state.allocator(), "t.xsh", source, .run);
        try testing.expect(result == .rejected);
    }
    const invalid_selector = try zxsh.prepare(state.allocator(), "t.xsh",
        \\pure first(value) { value }
        \\pure second(value) { value }
        \\let chosen = if 1 { (first) } else { (second) }
        \\print ${chosen(3)}
        \\
    , .run);
    try testing.expect(invalid_selector == .rejected);
    try testing.expectEqualStrings("check.if-condition", invalid_selector.rejected.diagnostics[0].code);
}

test "the verifier rejects a closed callable targeting an incompatible function" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena,
        \\type Callback = proc(value: Int) [] -> Int
        \\proc add(value: Int) [] -> Int { value + 1 }
        \\proc bad(value: Str) [] -> Int { 0 }
        \\let _ = bad("x")
        \\let cb: Callback = add
        \\print ${cb(1)}
        \\
    );
    const code = try arena.dupe(ir.Inst, program.code);
    const bad = for (program.functions, 0..) |function, index| {
        if (std.mem.eql(u8, function.name, "bad")) break @as(u32, @intCast(index));
    } else return error.TestUnexpectedResult;
    for (code) |*inst| {
        if (inst.op == .const_closed_callable) {
            inst.b = bad;
            break;
        }
    } else return error.TestUnexpectedResult;
    var invalid = program;
    invalid.code = code;
    try expectRejected(arena, invalid, "bad callable parameter");
}

test "broad Error matches retain their error family and fields" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error Trouble = Bad(message: Str)
        \\error Other = Bad(message: Str)
        \\proc get(wrong: Bool) [] -> Result[Int, Error] {
        \\  if wrong { return Err(Other.Bad("other")) }
        \\  return Err(Trouble.Bad("boom"))
        \\}
        \\match get(false) { Err(Trouble.Bad {message}) => print $message; else => print "wrong" }
        \\match get(true) { Err(Trouble.Bad {message}) => print $message; else => print "other" }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("boom\nother\n", ran.stdout);
}

test "closed generic callable refuses unchecked projection requirements" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\type Row = {name: Str}
        \\type Getter = pure(value: Row) -> Str
        \\pure field(value) { value.name }
        \\let stored: Getter = field
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "generic-callable.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, result.diagnostics[0].message, "inferred callable value") != null);
        },
    }
}

test "closed callable target is read before its argument effects" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Callback = proc(value: Int) [] -> Int
        \\proc first(value: Int) [] -> Int { value + 10 }
        \\proc second(value: Int) [] -> Int { value + 20 }
        \\var current: Callback = first
        \\proc change() [] -> Int { current = second; 1 }
        \\print ${current(change())}
        \\print ${current(1)}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("11\n21\n", ran.stdout);
}

test "returned and stored function values keep their declaration at each call" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const generic = try runCounted(arena,
        \\let marker = "capture:"
        \\pure attach(value) { {marker: marker, value: value} }
        \\let operation = attach
        \\pure factory() { operation }
        \\let make = factory()
        \\let integer = make(42)
        \\let text = make("demo")
        \\print f"{integer.marker}{integer.value} {text.value}"
        \\pure identity(value) { value }
        \\proc choose(flag) {
        \\  if flag { return identity }
        \\  return identity
        \\}
        \\let chosen = choose(true)?
        \\let number: Int = chosen(7)
        \\let word: Str = chosen("seven")
        \\print $number $word
        \\pure increment(value: Int) -> Int { value + 1 }
        \\proc ground() { return increment }
        \\let next = ground()?
        \\print ${next(value: 41)}
        \\let operations = {copy: identity}
        \\print ${operations.copy(3)} ${operations.copy("three")}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), generic.status);
    try testing.expectEqualStrings("capture:42 demo\n7 seven\n42\n3 three\n", generic.stdout);
    try testing.expectEqual(@as(u64, 0), generic.stats.live_bytes);
    try expectFirstCode(arena,
        \\var shared = {items: [0]}
        \\proc remember(value) {
        \\  shared.items = shared.items.push(value)
        \\  value
        \\}
        \\proc factory() { return remember }
        \\let captured = factory()?
        \\let text = captured("demo")
        \\
    , "check.type-mismatch");
    try expectFirstCode(arena,
        \\pure inc(value: Int) -> Int { value + 1 }
        \\let r = {copy: inc}
        \\print ${r.copy(2)}
        \\
    , "check.unknown-method");
    switch (try zxsh.prepare(arena, "t.xsh",
        \\proc read_value(value = env.get_or("NAME", "fallback")?) [env, error] -> Result[Str] { Ok(value) }
        \\proc retain(callback) { callback }
        \\proc denied() [error] -> Result[Str] {
        \\  let callback = retain(read_value)?
        \\  callback()
        \\}
        \\
    , .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("check.effect-violation", r.diagnostics[0].code);
            try testing.expectEqualStrings("effect `env` required by `callback` is not in caller's declared effects", r.diagnostics[0].message);
            try testing.expectEqualStrings("call chain: denied -> callback", r.diagnostics[0].note.?);
        },
    }
}

test "a callback application refuses what zxsh cannot bind yet" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    for ([_][]const u8{
        "pure ident(v, extra = 1) { v }\npure apply(cb, x) { cb(x) }\nprint apply(ident, 4)\n",
    }) |source| try expectRefusedSource(state.allocator(), source);
}

test "closed callables travel through declared returns and Result successes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\type Renderer = pure(value: Int) -> Int
        \\type Remember = proc(value: Int) -> Result[Int]
        \\var shared = {items: [0]}
        \\pure defaulted(value: Int = 1) -> Int { value * 2 }
        \\pure triple(value: Int) -> Int { value * 3 }
        \\pure renderer() -> Renderer { defaulted }
        \\proc remember(value: Int) -> Result[Int] {
        \\  shared.items = shared.items.push(value)
        \\  Ok(value)
        \\}
        \\proc keeper() -> Result[Remember] { Ok(remember) }
        \\proc factory(flag: Bool) -> Result[Renderer] {
        \\  if flag { return defaulted }
        \\  fail "no renderer"
        \\}
        \\let selected = renderer()
        \\print ${selected(value: 3)}
        \\let found = factory(true)?
        \\let fallback = factory(false) ?? triple
        \\print $found(4) $fallback(4)
        \\let stored = keeper()?
        \\let kept = stored(42)?
        \\print $kept ${shared.items.len()}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("6\n8 12\n42 2\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    switch (try zxsh.prepare(arena, "t.xsh",
        \\type Renderer = pure(value: Int) -> Int
        \\type Timed = proc(items: List[Int]) [time] -> Int
        \\pure wrong(item: Int) -> Int { 1 }
        \\proc reader(items: List[Int]) [env] -> Int { 1 }
        \\pure renderer() -> Renderer { wrong }
        \\proc timed() -> Result[Timed] { Ok(reader) }
        \\
    , .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 2), r.diagnostics.len);
            try testing.expectEqualStrings("`wrong` does not fit `pure(value: Int) [] -> Int`: parameter 1 is named `item`, expected `value`", r.diagnostics[0].message);
            try testing.expectEqualStrings("`reader` does not fit `proc(items: List[Int]) [time] -> Int`: it requires the `env` effect, which `[time]` does not allow", r.diagnostics[1].message);
        },
    }
    const prefix =
        \\type Renderer = pure(value: Int) -> Int
        \\pure double(value: Int) -> Int { value * 2 }
        \\
    ;
    for ([_][]const u8{
        "let held: Renderer = double\nlet erased: Any = held\n",
        "proc factory() -> Result[Renderer] { Ok(double) }\nlet erased: Any = factory()\n",
        "proc factory() -> Result[Renderer?] { Ok(double) }\n",
    }) |tail| try expectRefusedSource(arena, try std.mem.concat(arena, u8, &.{ prefix, tail }));
}

test "record fields hold closed callables and erased Pure handles" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\type Scale = pure(value: Int) -> Int
        \\type Reader = proc(name: Str) [io] -> Str
        \\type Holder = {op: Scale, read: Reader, handle: Pure, label: Str}
        \\pure first(value: Int) -> Int { value + 1 }
        \\pure second(value: Int) -> Int { value + 2 }
        \\pure answer() -> Int { 42 }
        \\proc fetch(name: Str) [io] -> Str { print f"got {name}"; name }
        \\proc argument() [io] -> Str { print "argument"; "A" }
        \\var holder: Holder = {op: first, read: fetch, handle: answer, label: "start"}
        \\pure scaled(value: Int) -> Int { holder.op(value) }
        \\proc replace() [] -> Unit {
        \\  holder.op = second
        \\  holder.handle = first
        \\}
        \\print ${scaled(40)} ${holder.read(argument())}
        \\replace()
        \\print ${scaled(40)} ${holder.read(name: "B")} ${holder.handle.call(1).require(Int)?}
        \\let maybe: Pure? = answer
        \\if let present = maybe { print ${present.call().require(Int)?} }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("argument\ngot A\n41 A\ngot B\n42 B 2\n42\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const prefix =
        \\type Reader = proc(name: Str) [io] -> Str
        \\type Unchecked = proc(name: Str) -> Str
        \\type State = {read: Reader, raw: Unchecked}
        \\proc fetch(name: Str) [io] -> Str { name }
        \\proc plain(name: Str) -> Str { name }
        \\let state: State = {read: fetch, raw: plain}
        \\pure answer() -> Int { 42 }
        \\let handle: Pure = answer
        \\
    ;
    const cases = [_]struct { tail: []const u8, code: []const u8, message: []const u8 }{
        .{ .tail = "proc quiet() [] -> Str { state.read(\"x\") }\n", .code = "check.effect-violation", .message = "effect `io` required by `read` is not in caller's declared effects" },
        .{ .tail = "proc unknown() [] -> Str { state.raw(\"x\") }\n", .code = "check.effect-violation", .message = "callable `raw` has an unknown or unrestricted effect contract; use a named callable with checked effects or establish an explicit checked contract at its declaration" },
        .{ .tail = "let direct = handle()\n", .code = "check.unresolved-call", .message = "unresolved pure function call `handle`" },
    };
    for (cases) |case| switch (try zxsh.prepare(arena, "t.xsh", try std.mem.concat(arena, u8, &.{ prefix, case.tail }), .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings(case.code, r.diagnostics[0].code);
            try testing.expectEqualStrings(case.message, r.diagnostics[0].message);
        },
    };
    try expectRefusedSource(arena,
        \\type Scale = pure(value: Int) -> Int
        \\type Holder = {op: Scale?, label: Str}
        \\
    );
}

test "a value if selects between callables of one contract" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\pure increment(value: Int) -> Int { value + 1 }
        \\pure decrement(value: Int) -> Int { value - 1 }
        \\pure identity(value) { value }
        \\pure other(value) { value }
        \\let flag = false
        \\let closed = if flag {
        \\  let candidate = increment
        \\  candidate
        \\} else {
        \\  let candidate = decrement
        \\  candidate
        \\}
        \\let up = increment
        \\let down = decrement
        \\let aliased = if true { up } else { down }
        \\let first = identity
        \\let spare = other
        \\let generic = if flag { first } else { spare }
        \\print ${closed(value: 3)} ${aliased(3)} ${generic(42)} ${generic("x")}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("2 4 42 x\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try expectRefusedSource(arena,
        \\pure increment(value: Int) -> Int { value + 1 }
        \\pure other(item: Int) -> Int { item - 1 }
        \\let up = increment
        \\let down = other
        \\let selected = if true { up } else { down }
        \\
    );
}

test "nested generic selections keep every branch target" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure one(value) { [value] }
        \\pure two(value) { [value, value] }
        \\pure three(value) { [value, value, value] }
        \\let a = one
        \\let b = two
        \\let c = three
        \\let yes = true
        \\let no = false
        \\let inner = if no { a } else { b }
        \\let outer = if yes { inner } else { c }
        \\let other = if no { inner } else { c }
        \\let first = if yes { a } else { inner }
        \\let copied = outer
        \\print ${inner(1).len()} ${outer(1).len()} ${other("x").len()} ${first(1).len()} ${copied("y").len()}
        \\proc pick(flag) {
        \\  let local = if flag { inner } else { c }
        \\  local(5).len()
        \\}
        \\print ${pick(true)?} ${pick(false)?}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("2 2 3 1 2\n2 3\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "an inferred error fallback uses the specialized Result failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure handled(value, backup) { value ?? { |error| backup } }
        \\let failure: Result[Int, Str] = Err("failure")
        \\assert handled(failure, 9) == 9
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "an error fallback on a compound open Result is refused, not rejected" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    try expectRefusedSource(state.allocator(),
        \\pure handled(value) { let inner = Ok(value); inner ?? { |error| value } }
        \\print handled(9)
        \\
    );
}

test "a function value is refused where its declaration would be lost" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const prefix =
        \\pure inc(value: Int) -> Int { value + 1 }
        \\pure dec(value: Int) -> Int { value - 1 }
        \\pure up() { inc }
        \\pure down() { dec }
        \\let a = up()
        \\let b = down()
        \\
    ;
    for ([_][]const u8{
        "let listed = [a]\n",
        "let keyed = {[\"k\"]: a}\n",
        "let both = [a, b]\n",
        "let same = a == b\n",
        "pure wrap(value) { [value] }\nlet wrapped = wrap(a)\n",
    }) |tail| try expectRefusedSource(arena, try std.mem.concat(arena, u8, &.{ prefix, tail }));
}

test "enum payload values preserve identity and aliases" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\enum Event { Ready, Count(Int), Text(Str) }
        \\let n = Count(5)
        \\let alias = n
        \\assert alias == Count(5)
        \\assert alias != Count(6)
        \\assert Ready != n
        \\let text = Text("abc")
        \\assert text == Text("abc")
        \\print "ok"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("ok\n", ran.stdout);
}

test "known tag patterns infer the enum and check dynamic family identity" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\enum E { A(Int), B }
        \\enum F { C(Int) }
        \\pure infer(value, marker) -> Int {
        \\  let _ = marker
        \\  match value { A(n) => n, B => 0 }
        \\}
        \\pure decode(value: Any) -> Int { match value { A(n) => n, else => 0 } }
        \\assert infer(A(7), "marker") == 7
        \\assert infer(B, 1) == 0
        \\assert decode(A(7)) == 7
        \\assert decode(B) == 0
        \\assert decode(C(7)) == 0
        \\assert decode(4) == 0
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "dynamic enum tests refuse nested nominal payloads before lowering" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const sources = [_][]const u8{
        "nominal type Person = {name: Str}\nenum E { A(Person), B }\npure decode(value: Any) -> Bool { if let A(_) = value { return true }; false }\n",
        "nominal type Person = {name: Str}\nenum E { A(List[Person]), B }\npure decode(value: Any) -> Bool { if let A(_) = value { return true }; false }\n",
    };
    for (sources) |source| switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code),
    };
}

test "widened errors retain the declared facets of their own variant" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error FetchError = Refused(port: Int) : PermissionDenied, Timeout, Transient | Usage
        \\pure delayed(problem: Error) -> Bool {
        \\  match problem { is Timeout => true, else => false }
        \\}
        \\let refused: Error = FetchError.Refused(22)
        \\assert refused is PermissionDenied == true
        \\assert refused is Timeout == true
        \\assert refused is Transient == true
        \\assert delayed(refused)
        \\let other: Error = FetchError.Usage("bad input")
        \\assert other is Timeout == false
        \\assert other is Transient == false
        \\assert !delayed(other)
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "facet matches on proven scalar Any values fall through" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error E = Missing : NotFound
        \\pure text() -> Any { "plain" }
        \\let value = text()
        \\let alias = value
        \\let out = match alias { is NotFound => 1, else => 2 }
        \\assert out == 2
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    const sources = [_][]const u8{
        "error E = A : NotFound\npure error_value() -> Any { E.A() }\nlet x = error_value()\nlet _ = match x { is NotFound => 1, else => 0 }\n",
        "error E = A : NotFound\npure error_result() -> Any { Err(E.A()) }\nlet x = error_result()\nlet _ = match x { is NotFound => 1, else => 0 }\n",
    };
    for (sources) |source| switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code),
    };
    switch (try zxsh.prepare(state.allocator(), "t.xsh", "let x: Any = \"plain\"\nlet _ = match x { is ImaginaryFacet => 1, else => 0 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("check.pattern-constructor", result.diagnostics[0].code),
    }
}

test "capitalized patterns on Any are not treated as catch-all bindings" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\enum E { A, B(Int) }
        \\pure decode(value: Any) -> Bool { match value { B => true, else => false } }
        \\assert !decode(3)
        \\
    ;
    switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("check.pattern-capitalized-binding", result.diagnostics[0].code),
    }
    const alternatives =
        \\enum E { A, B, C }
        \\pure decode(value: Any) -> Bool { match value { A | B => true, else => false } }
        \\assert !decode(3)
        \\
    ;
    switch (try zxsh.prepare(state.allocator(), "t.xsh", alternatives, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code),
    }
    const ran = try runCounted(state.allocator(),
        \\enum E { A, B }
        \\pure decode(value: Any) -> Bool { match value { A => true, else => false } }
        \\assert !decode(3)
        \\assert decode(A)
        \\assert !decode(B)
        \\print "ok"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("ok\n", ran.stdout);
}

test "target typed enum payloads preserve their arguments" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\enum Event { Ready, Count(Int) }
        \\pure consume(value: Event) -> Bool { value == Count(7) }
        \\print consume(.Count(7))
        \\print consume(.Count(8))
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("true\nfalse\n", ran.stdout);
}

test "a parenthesized multiline match propagates its selected Result" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error Stop = Bad(message: Str)
        \\proc check(x: Int) [error] -> Result[Int] {
        \\  return Err(Stop.Bad(message: "handled")) when x == 2
        \\  Ok(x)
        \\}
        \\proc replaced(x: Int) [error] -> Result[Int] {
        \\  let value = (match check(x) {
        \\    Ok(v) => Ok(v)
        \\    Err(_) => Err(Stop.Bad(message: "replacement"))
        \\  })?
        \\  value
        \\}
        \\proc nested(x: Int) [error] -> Result[Result[Unit]] {
        \\  let _ = check(x)?
        \\  Ok(Ok())
        \\}
        \\proc fallback(x: Int) [error] -> Result[Int] {
        \\  nested(x) ?? Err(Stop.Bad(message: "nested replacement"))
        \\  1
        \\}
        \\match replaced(2) {
        \\  Ok(_) => { print "unexpected" },
        \\  Err(e) => { print $e.message },
        \\}
        \\match fallback(2) { Ok(v) => print $v; Err(e) => print $e.message }
        \\match fallback(1) { Ok(v) => print $v; Err(_) => print "unexpected" }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("replacement\nnested replacement\n1\n", ran.stdout);
}

test "an ungrouped if or match operand is rejected" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    for ([_][]const u8{
        "let n = 1\nlet v = 1 + match n { 1 => 2, else => 3 }\n",
        "let n = 1\nlet v = if n == 1 { 2 } else { 3 } + 1\n",
        "pure f(x: Int) -> Result[Int] { Ok(x) }\nproc g() [error] -> Result[Int] { let v = match f(1) { Ok(v) => Ok(v), Err(e) => Err(e) }?\n v }\n",
    }) |source| try expectFirstCode(state.allocator(), source, "check.ambiguous-grouping");
}

test "Result matches select guarded, literal and error payload arms in order" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error F = A(n: Int) | B(n: Int)
        \\pure f(x: Int) -> Result[Int, F] {
        \\  return Err(.A(n: 1)) when x == 1
        \\  return Err(.B(n: 2)) when x == 2
        \\  Ok(x)
        \\}
        \\pure g(x: Int) -> Result[Int] {
        \\  return Err(F.A(n: x)) when x > 6
        \\  Ok(x)
        \\}
        \\for x in [0, 1, 2, 3] {
        \\  let value = match f(x) {
        \\    Err(F.A {n}) => n,
        \\    Ok(0) => 100,
        \\    Ok(k) if k > 2 => k + 20,
        \\    else => 99,
        \\  }
        \\  print $value
        \\}
        \\for x in [1, 7, 8] {
        \\  match g(x) {
        \\    Ok(_) => print "ok"
        \\    Err(F.A {n: 7}) => print "seven"
        \\    Err(F.A {n}) => print "other" $n
        \\  }
        \\}
        \\let broad: Result[Unit, Error] = try { assert false, "broad" }
        \\match broad {
        \\  Err(F.A {n}) => print $n
        \\  Err(AssertionError.Failed {message}) => print $message
        \\  else => print "unexpected"
        \\}
        \\match f(2) {
        \\  Err(F.A {n}) => print $n
        \\  Err(F.B {n: 3}) => print "three"
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("100\n1\n99\n23\nok\nseven\nother 8\nassertion failed: false: broad\n", ran.stdout);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "match-no-arm") != null);
}

test "a value Result match needs a catch-all for each side" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    for ([_][]const u8{
        "error F = A(n: Int)\npure f() -> Result[Int, F] { Ok(1) }\nlet v = match f() {\n  Err(F.A {n}) => n\n  Ok(k) => k\n}\n",
        "let value: Result[Int, Str] = Err(\"details\")\nlet result = match value { Err(\"details\") => true, Ok(_) => false }\n",
        "pure f() -> Result[Bool] { Ok(true) }\nlet v = match f() {\n  Ok(true) => 1\n  Ok(false) => 2\n  Err(_) => 3\n}\n",
    }) |source| try expectFirstCode(state.allocator(), source, "check.match-value-exhaustive");
    try expectFirstCode(state.allocator(), "pure f() -> Result[Int] { Ok(1) }\nmatch f() { Ok(P) => print $P; Err(_) => print \"e\" }\n", "check.pattern-capitalized-binding");
    for ([_][]const u8{
        "pure f() -> Result[Int] { Ok(1) }\nmatch f() {\n  Ok(_) => print \"a\"\n  Ok(1) | Ok(2) => print \"b\"\n  Err(_) => print \"c\"\n}\n",
        "enum E { P, Q }\npure f() -> Result[E] { Ok(P) }\nproc show() {\n  match f() {\n    Ok(P) => print \"p\"\n    Err(_) => print \"e\"\n  }\n}\n",
    }) |source| try expectRefusedSource(state.allocator(), source);
}

test "a proc tail match may leave subjects unmatched until runtime" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc show(x: Int) {
        \\  match x {
        \\    2 => { match x { 2 => print "two"; 5 => print "five" } }
        \\    3 => print "three"
        \\  }
        \\}
        \\show(2)
        \\show(9)
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("two\n", ran.stdout);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "match-no-arm") != null);
    try expectFirstCode(state.allocator(), "enum E { P, Q }\nproc f(x: E) {\n  match x {\n    P => print \"a\"\n  }\n}\n", "check.non-exhaustive-match");
    try expectFirstCode(state.allocator(), "proc f(x: Int) -> Int {\n  match x {\n    2 => 1\n  }\n}\n", "check.match-value-exhaustive");
    try expectFirstCode(state.allocator(), "pure f(x: Int) {\n  match x {\n    2 => 1\n  }\n}\n", "check.match-value-exhaustive");
}

test "retry selectors name the whole failure family and allow inferred error-free procs" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\var attempts = 0
        \\proc attempt() -> Int { attempts += 1; attempts }
        \\let result: Result[Unit, AssertionError] = retry [0ms] on (AssertionError) {
        \\  assert attempt() == 2, "retry assertion"
        \\}
        \\match result { Ok(_) => print "done"; Err(_) => print "unexpected" }
        \\print $attempts
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n2\n", ran.stdout);
    try expectFirstCode(state.allocator(), "error Other = Failed(message: Str)\nlet r: Result[Unit, AssertionError] = retry [] on (Other) { assert false }\n", "check.pattern-type");
    try expectFirstCode(state.allocator(), "error Other = Failed(message: Str)\nlet r: Result[Unit, AssertionError] = retry [] on (\n  Other\n) { assert false }\n", "check.pattern-type");
    const wildcard = try runCounted(state.allocator(), "error F = Busy | Gone\nlet r = retry [] on (\n  F.Busy {..} |\n  F.Gone {..}\n) { 5 }\nprint (r ?? 0)\n", &.{});
    try testing.expectEqual(@as(u8, 0), wildcard.status);
    try testing.expectEqualStrings("5\n", wildcard.stdout);
    try expectFirstCode(state.allocator(), "error F = Busy | Gone\nlet r = retry [] on (\n  F.Busy {..} |\n  F.Gone {message}\n) { 5 }\n", "check.pattern-test-binding");
    try expectRefusedSource(state.allocator(), "proc fails() -> Int { let value = \"x\".parse_int()?; value }\nlet r = retry [] { fails() }\n");
}

test "retry joins mixed supported failures as Error" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\var attempts = 0
        \\proc tick() -> Result[Int] { attempts += 1; attempts }
        \\let result = retry [0ms, 0ms] {
        \\  assert tick()? == 3
        \\  let _ = attempts
        \\}
        \\match result { Ok(_) => print "done"; Err(_) => print "unexpected" }
        \\print $attempts
        \\
    , &.{});
    if (ran.status != 0) std.debug.print("{s}", .{ran.stderr});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n3\n", ran.stdout);

    const cases = [_]struct { source: []const u8, stdout: []const u8 }{
        .{
            .source =
            \\var attempts = 0
            \\proc string_failure() -> Result[Int, Str] { Err("bad") }
            \\let result = retry [0ms] {
            \\  attempts += 1
            \\  if attempts == 1 { let _ = string_failure()? }
            \\  assert false
            \\}
            \\match result { Ok(_) => print "ok"; Err(AssertionError.Failed {message}) => print "assert"; Err(_) => print "other" }
            \\print $attempts
            \\
            ,
            .stdout = "assert\n2\n",
        },
        .{
            .source =
            \\var attempts = 0
            \\proc untyped() -> Result[Int] { attempts += 1; Err(error.failure("untyped")) }
            \\proc string_failure() -> Result[Int, Str] { attempts += 1; Err("bad") }
            \\let result = retry [0ms] {
            \\  if attempts == 0 {
            \\    let _ = string_failure()?
            \\  } else {
            \\    let _ = untyped()?
            \\  }
            \\}
            \\match result { Ok(_) => print "ok"; Err(_) => print "err" }
            \\print $attempts
            \\
            ,
            .stdout = "err\n2\n",
        },
        .{
            .source =
            \\error LocalError = Failed(message: Str)
            \\var attempts = 0
            \\proc family_failure() -> Result[Int, LocalError] { attempts += 1; Err(LocalError.Failed(message: "family")) }
            \\proc string_failure() -> Result[Int, Str] { attempts += 1; Err("bad") }
            \\let result = retry [0ms] {
            \\  if attempts == 0 {
            \\    let _ = string_failure()?
            \\  } else {
            \\    let _ = family_failure()?
            \\  }
            \\}
            \\match result { Ok(_) => print "ok"; Err(LocalError.Failed {message}) => print $message; Err(_) => print "other" }
            \\print $attempts
            \\
            ,
            .stdout = "family\n2\n",
        },
        .{
            .source =
            \\proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
            \\let result = retry [] { assert true; untyped() }
            \\match result { Ok(_) => print "ok"; Err(_) => print "err" }
            \\
            ,
            .stdout = "err\n",
        },
        .{
            .source =
            \\proc string_failure() -> Result[Int, Str] { Err("bad") }
            \\let result = retry [] { assert true; let _ = string_failure()? }
            \\match result { Ok(_) => print "ok"; Err(error) => print $error.message }
            \\
            ,
            .stdout = "bad\n",
        },
        .{
            .source =
            \\var attempts = 0
            \\proc untyped() -> Result[Int] { attempts += 1; Err(error.failure("untyped")) }
            \\proc string_failure() -> Result[Int, Str] { attempts += 1; Err("bad") }
            \\let result = retry [0ms] {
            \\  if attempts == 0 { let _ = string_failure()? }
            \\  assert true
            \\  untyped()
            \\}
            \\match result { Ok(_) => print "ok"; Err(error) => print $error.message }
            \\print $attempts
            \\
            ,
            .stdout = "untyped\n2\n",
        },
        .{
            .source =
            \\error LocalError = Failed(message: Str)
            \\var attempts = 0
            \\proc untyped() -> Result[Int] { attempts += 1; Err(error.failure("untyped")) }
            \\proc family_failure() -> Result[Int, LocalError] { attempts += 1; Err(LocalError.Failed(message: "family")) }
            \\proc string_failure() -> Result[Int, Str] { attempts += 1; Err("bad") }
            \\let result = retry [0ms] {
            \\  if attempts == 0 { let _ = string_failure()? }
            \\  if attempts == 1 { let _ = family_failure()? }
            \\  untyped()
            \\}
            \\match result { Ok(_) => print "ok"; Err(error) => print $error.message }
            \\print $attempts
            \\
            ,
            .stdout = "family\n2\n",
        },
        .{
            .source =
            \\error LocalError = Failed(message: Str)
            \\var attempts = 0
            \\proc untyped() -> Result[Int] { attempts += 1; Err(error.failure("untyped")) }
            \\proc family_failure() -> Result[Int, LocalError] { attempts += 1; Err(LocalError.Failed(message: "family")) }
            \\let result = retry [0ms] {
            \\  if attempts == 0 { let _ = family_failure()? }
            \\  untyped()
            \\}
            \\match result { Ok(_) => print "ok"; Err(error) => print $error.message }
            \\print $attempts
            \\
            ,
            .stdout = "untyped\n2\n",
        },
    };
    for (cases) |case| {
        const mixed = try runCounted(state.allocator(), case.source, &.{});
        if (mixed.status != 0) std.debug.print("{s}", .{mixed.stderr});
        try testing.expectEqual(@as(u8, 0), mixed.status);
        try testing.expectEqualStrings(case.stdout, mixed.stdout);
    }
    try expectRefusedSource(state.allocator(), "proc untyped() -> Result[Int] { Err(error.failure(\"untyped\")) }\nproc string_failure() -> Result[Int, Str] { Err(\"bad\") }\nlet result = retry [] { let _ = string_failure()?; untyped() }\n");
    try expectRefusedSource(state.allocator(), "proc untyped() -> Result[Int] { Err(error.failure(\"untyped\")) }\nproc string_failure() -> Result[Int, Str] { Err(\"bad\") }\nlet result = retry [] { let _ = untyped()?; string_failure() }\n");
    try expectFirstCode(state.allocator(), "proc untyped() -> Result[Int] { Err(error.failure(\"untyped\")) }\nproc string_failure() -> Result[Int, Str] { Err(\"bad\") }\nlet result: Result[Unit, Error] = retry [] { let _ = untyped()?; let _ = string_failure()? }\n", "check.type-mismatch");
    try expectFirstCode(state.allocator(), "proc string_failure() -> Result[Int, Str] { Err(\"bad\") }\nlet result: Result[Unit, Str] = retry [] { assert true; let _ = string_failure()? }\n", "check.type-mismatch");

    const display_cases = [_][]const u8{
        "proc untyped() -> Result[Int] { Err(error.failure(\"untyped\")) }\nproc string_failure() -> Result[Int, Str] { Err(\"bad\") }\nlet result = retry [] { let _ = untyped()?; let _ = string_failure()? }\nprint $result\n",
        "proc string_failure() -> Result[Int, Str] { Err(\"bad\") }\nlet result = retry [] { assert true; let _ = string_failure()? }\nprint $result\n",
        "error LocalError = Failed(message: Str)\nproc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: \"bad\")) }\nproc string_failure() -> Result[Int, Str] { Err(\"bad\") }\nlet result = retry [] { let _ = family_failure()?; let _ = string_failure()? }\nprint $result\n",
    };
    for (display_cases) |source| {
        switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |rejected| {
                try testing.expectEqualStrings("check.display-conversion", rejected.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, rejected.diagnostics[0].label, "Result[Unit, Error]") != null);
            },
        }
    }
}

test "removed membership methods are rejected on maps and records" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    for ([_][]const u8{
        "let values: Map[Int, Str] = {[1]: \"one\"}\nlet found = values.has(1)\n",
        "let fields = {a: 1}\nlet found = fields.has(\"a\")\n",
    }) |source| try expectFirstCode(state.allocator(), source, "check.removed-membership");
}

test "partial Result variant match executes matching arms and fails on another variant" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error FetchError = Usage | Offline : Timeout
        \\pure fetch(step: Int) -> Result[Int, FetchError] {
        \\  return Err(.Usage()) when step == 0
        \\  return Err(.Offline()) when step == 1
        \\  Ok(step)
        \\}
        \\for step in [2, 0, 1] {
        \\  match fetch(step) {
        \\    Ok(value) => print $value
        \\    Err(.Usage) => print "usage"
        \\  }
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("2\nusage\n", ran.stdout);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "match-no-arm") != null);
}

test "Result variant patterns on non-family failures are refused safely" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\pure fetch() -> Result[Int, Str] { Err("oops") }
        \\match fetch() {
        \\  Ok(value) => print $value
        \\  Err(.Usage) => print "usage"
        \\}
        \\
    ;
    switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code),
    }
}

test "pattern conditions bind fields at each error variant's position" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error F = A(message: Str, number: Int) | B(number: Int, message: Str)
        \\proc show(failure: F) {
        \\  if let (F.A {message} | F.B {message}) as original = failure { print $message ${original.message} }
        \\}
        \\show(F.A(message: "a", number: 1))
        \\show(F.B(number: 2, message: "b"))
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("a a\nb b\n", ran.stdout);
}

test "other shared error payload fields are not exposed as family fields" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\error F = A(name: Str) | B(name: Str)
        \\pure name(value: F) -> Str { value.name }
        \\
    ;
    switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code),
    }
}

test "non-text message payloads do not become error family messages" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\error F = A(message: Int) | B(message: Int)
        \\pure read(value: F) -> Int { value.message }
        \\
    ;
    switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("check.type-mismatch", result.diagnostics[0].code),
    }
    const ran = try runCounted(state.allocator(),
        \\error F = A(message: Int) | B(message: Int)
        \\error G = Only(message: Int)
        \\pure read(value: F) -> Str { value.message }
        \\pure single(value: G) -> Str { value.message }
        \\print read(F.B(message: 5))
        \\print single(G.Only(message: 3))
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("F.B\nG.Only\n", ran.stdout);
}

test "pattern tests do not introduce bindings" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source = "enum E { A, B(Int) }\nlet e: E = B(3)\nassert e is B(x)\n";
    switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expectEqualStrings("check.pattern-test-binding", result.diagnostics[0].code),
    }
}

test "enum pattern loops re-evaluate the subject and bind the matched payload" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\enum E { A, B(Int) }
        \\var current: E = B(3)
        \\while let B(n) = current { print $n; current = A }
        \\if let B(n) = current { print $n } else { print "done" }
        \\assert current is A
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("3\ndone\n", ran.stdout);
}

test "prepared enum payload constants retain their values" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\const first = later + 1
        \\const later = 4
        \\enum Event { Ready, Count(Int) }
        \\const event: Event = Count(first)
        \\assert event == Count(5)
        \\assert event != Count(6)
        \\print "ok"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("ok\n", ran.stdout);
}

test "discarded enum payloads release their fields and aliases" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\enum Event { Text(Str) }
        \\var i = 0
        \\while i < 100 {
        \\  let original = Text(f"item {i}")
        \\  let alias = original
        \\  assert alias == Text(f"item {i}")
        \\  i += 1
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "enum payload construction cleans up after allocation failures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const p = try zxsh.prepare(state.allocator(), "t.xsh",
        \\enum Event { Text(Str) }
        \\let value = Text(f"item {7}")
        \\let alias = value
        \\assert alias == Text("item 7")
        \\
    , .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "the verifier rejects enum payloads for the wrong variant" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena,
        \\enum Event { Ready, Count(Int) }
        \\let value = Count(3)
        \\assert value != Ready
        \\
    );
    const code = try arena.dupe(ir.Inst, program.code);
    for (code) |*inst| {
        if (inst.op == .enum_new) {
            inst.b = 0;
            break;
        }
    } else return error.TestUnexpectedResult;
    var invalid = program;
    invalid.code = code;
    try expectRejected(arena, invalid, "bad enum payload");
}

test "enum payloads keep list values when an alias changes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\enum Event { Values(List[Int]) }
        \\var xs = [1]
        \\let stored = Values(xs)
        \\xs += [2]
        \\assert stored == Values([1])
        \\assert stored != Values(xs)
        \\print "ok"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("ok\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "inferred pure Result bodies propagate failures after local bindings" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure propagated(value: Str) { let parsed = value.parse_int()?; Ok(parsed) }
        \\pure nested(value: Str) { if true { let parsed = value.parse_int()?; Ok(parsed) } else { Ok(8) } }
        \\assert propagated("bad") is Err(_)
        \\assert nested("bad") is Err(_)
        \\assert nested("4")? == 4
        \\print (propagated("4")?)
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("4\n", ran.stdout);
}

test "inferred pure non-Result bodies reject propagation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "t.xsh", "pure parsed(value: Str) { value.parse_int()? }\n", .run);
    try testing.expect(result == .rejected);
    try testing.expectEqualStrings("check.try-context", result.rejected.diagnostics[0].code);
}

test "incompatible inferred Result failure domains do not offer plain-match repairs" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "t.xsh",
        \\pure attempt(flag: Bool, value: Int) {
        \\  if flag { return Err("stop") }
        \\  Ok(value)
        \\}
        \\let result = attempt(true, 7)
        \\match result { Err(problem) => print $problem.message; Ok(_) => print "unexpected" }
        \\
    , .run);
    try testing.expect(result == .rejected);
    try testing.expectEqualStrings("check.type-mismatch", result.rejected.diagnostics[0].code);
    var found = false;
    for (result.rejected.diagnostics[1..]) |diagnostic| {
        if (!std.mem.eql(u8, diagnostic.code, "check.pattern-type")) continue;
        found = true;
        try testing.expectEqualStrings("constructor patterns require a Result value", diagnostic.label);
        try testing.expect(diagnostic.note == null);
        try testing.expect(diagnostic.help == null);
    }
    try testing.expect(found);
}

test "inferred pure Err tails need a return annotation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    for ([_][]const u8{
        "error Failure = Bad(message: Str)\npure failed() { Err(Failure.Bad(\"bad\")) }\n",
        "pure failed() { Err(\"bad\") }\n",
    }) |source| {
        const result = try zxsh.prepare(state.allocator(), "t.xsh", source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqual(@as(usize, 2), result.rejected.diagnostics.len);
        try testing.expectEqualStrings("check.type-mismatch", result.rejected.diagnostics[0].code);
        try testing.expectEqualStrings("check.infer-return", result.rejected.diagnostics[1].code);
    }
    const ran = try runCounted(state.allocator(),
        \\error Failure = Bad(message: Str)
        \\pure selected(flag: Bool) { if flag { Ok(1) } else { Err(Failure.Bad("bad")) } }
        \\pure reversed(flag: Bool) { if flag { Err(Failure.Bad("bad")) } else { Ok(1) } }
        \\assert selected(true)? == 1
        \\assert selected(false) is Err(_)
        \\assert reversed(false)? == 1
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "inferred pure recursive Result subjects respect pattern bindings" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const invalid = "pure selected(outcome: Result[Int]) { if let Ok(selected) = selected(outcome) { selected } else { 0 } }\n";
    const result = try zxsh.prepare(state.allocator(), "t.xsh", invalid, .run);
    try testing.expect(result == .rejected);
    try testing.expectEqual(@as(usize, 1), result.rejected.diagnostics.len);
    try testing.expectEqualStrings("check.type-mismatch", result.rejected.diagnostics[0].code);
    const recursive = "pure recur(outcome: Result[Int]) { if let Ok(value) = recur(outcome) { Ok(value) } else { Ok(0) } }\n";
    try testing.expect((try zxsh.prepare(state.allocator(), "t.xsh", recursive, .run)) == .program);
    const ran = try runCounted(state.allocator(),
        \\pure selected(outcome: Result[Int]) { if let Ok(selected) = outcome { selected + 1 } else { 0 } }
        \\assert selected(Ok(3)) == 4
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

const Ran = struct {
    status: u8,
    stdout: []const u8,
    stderr: []const u8,
    stats: zxsh.eval.Stats,
};

test "guarded command hops propagate before method and slice access" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc inspect(command: Str) -> Result[Str] {
        \\  let rows = [row for row in run.text /bin/sh -c $command?.lines()]
        \\  assert rows.len() == 1
        \\  Ok((run.text /bin/sh -c $command)?[0..1])
        \\}
        \\assert inspect("echo hello")? == "h"
        \\assert inspect("exit 3") is Err(_)
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    const bad = try zxsh.prepare(state.allocator(), "guard.xsh",
        \\pure both(s: Str) -> Result[Str?] { Ok(s) }
        \\pure upper(s: Str) -> Result[Str?] { Ok(both(s)?.upper()) }
        \\
    , .check);
    try testing.expect(bad == .rejected);
    try testing.expectEqualStrings("check.optional-method", bad.rejected.diagnostics[0].code);
    try testing.expectEqualStrings("Result propagation leaves an Optional receiver; guard the next hop explicitly", bad.rejected.diagnostics[0].message);
    try expectDiagnostic(state.allocator(),
        \\let text = run.text echo "plain"?.trim()
        \\
    , "check.null-safe-field");
    try expectDiagnostic(state.allocator(),
        \\pure rows() -> Result[List[Str]?] { Ok(["item"]) }
        \\pure first() -> Result[Str] { Ok(rows()?[0]) }
        \\
    , "check.null-safe-index");
}

test "only a pulling Result function owns the producer error after unwind" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\error Pull = Late
        \\pure fail_item() -> Result[Int, Pull] { Err(.Late("later")) }
        \\stream rows() [error] -> Stream[Int] { yield 1; yield fail_item()? }
        \\
    ;
    const program = try zxsh.prepare(state.allocator(), "pull.xsh", source ++
        \\proc total() [error] -> Result[Int] {
        \\  let items = rows() |> collect()
        \\  Ok(items.len())
        \\}
        \\let saved = total()
        \\assert saved is Err(Pull.Late)
        \\if let Err(problem) = saved { assert problem.message == "later" } else { assert false }
        \\
    , .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    const plain = try runCounted(state.allocator(),
        \\error Pull = Late
        \\stream rows() [error] -> Stream[Int] { yield 1; yield Err(Pull.Late("later"))? }
        \\proc total() -> Int { rows() |> sum() }
        \\proc outer() -> Result[Int] { Ok(total()) }
        \\assert outer() is Err(_)
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), plain.status);
    try testing.expect(std.mem.indexOf(u8, plain.stderr, "Pull.Late: later") != null);
}

test "stream propagation reports the error excerpt and retains the producer call path" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const typed =
        \\error RowsError = Read(message: Str)
        \\proc source() [] -> Result[List[Int], RowsError] { Err(RowsError.Read(message: "bad rows")) }
        \\stream rows() [error] -> Stream[Int] { yield @source()? }
        \\
    ;
    const untyped =
        \\stream rows() [error] -> Stream[Int] { yield "bad".parse_int()? }
        \\
    ;
    for ([_][]const u8{ typed, untyped }, [_][]const u8{ "RowsError.Read: bad rows", "parse-int: invalid integer `bad`" }, [_][]const u8{ "bad rows", "invalid integer `bad`" }) |source, detail, message| {
        const loop = "for row in rows() { print $row }";
        const script = try runCounted(arena, try std.mem.concat(arena, u8, &.{ source, loop, "\n" }), &.{});
        const main = try runCounted(arena, try std.mem.concat(arena, u8, &.{ source, "proc main() [io, error] { ", loop, " }\n" }), &.{});
        for ([_]Ran{ script, main }) |ran| {
            try testing.expect(ran.status != 0);
            try testing.expect(std.mem.indexOf(u8, ran.stderr, detail) != null);
            try testing.expect(std.mem.indexOf(u8, ran.stderr, "stream rows at ") != null);
        }
        try testing.expect(std.mem.startsWith(u8, script.stderr, "err[runtime.error]: "));
        try testing.expectEqualStrings(message, script.stderr["err[runtime.error]: ".len .. std.mem.indexOfScalar(u8, script.stderr, '\n').?]);
        try testing.expect(std.mem.startsWith(u8, main.stderr, "err: "));
    }
}

test "process stream exits report the consuming procedure when propagated" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const run = "let rows = run.stream --text /bin/sh -c \"echo row; exit 2\"\nfor row in rows { print $row }\n";
    const script = try runCounted(arena, run, &.{});
    try testing.expect(std.mem.startsWith(u8, script.stderr, "err[runtime.error]: `/bin/sh` exited with status 2\n"));
    const proc = try runCounted(arena, try std.mem.concat(arena, u8, &.{
        "proc consume() -> Result[Unit] {\n", run, "return Ok()\n}\nconsume()?\n",
    }), &.{});
    try testing.expectEqual(@as(u8, 3), proc.status);
    try testing.expectEqualStrings("row\n", proc.stdout);
    try testing.expect(std.mem.startsWith(u8, proc.stderr, "err: `/bin/sh` exited 2\n"));
    try testing.expect(std.mem.indexOf(u8, proc.stderr, "call path:\n  1. proc consume at ") != null);
    const plain = try runCounted(arena, try std.mem.concat(arena, u8, &.{
        "proc consume() -> Int {\n", run, "return 1\n}\nprint (consume())\n",
    }), &.{});
    try testing.expectEqual(@as(u8, 3), plain.status);
    try testing.expectEqualStrings("row\n", plain.stdout);
    try testing.expect(std.mem.startsWith(u8, plain.stderr, "err[runtime.error]: `/bin/sh` exited with status 2\n"));
    try testing.expect(std.mem.indexOf(u8, plain.stderr, "call path:") == null);
}

test "scalar comprehension retains its collection contract" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\for character in "café" { print $character }
        \\for octet in b"\0\xff" { print $octet }
        \\let widths = [character.byte_len() for character in "éx"]
        \\print widths.len()
        \\
    ;
    const ran = try runCounted(state.allocator(), source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("c\na\nf\né\n0\n255\n2\n", ran.stdout);
    const explicit_collect = "let values = collect { yield 1 }\nprint ${values.len()}\n";
    switch (try zxsh.prepare(state.allocator(), "collect.xsh", explicit_collect, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expect(result.diagnostics.len != 0);
            try testing.expectEqualStrings("compact.indexed-build", result.diagnostics[0].code);
        },
    }
    const in_proc = "proc f() -> Int {\n  let values = collect { yield 1 }\n  values.len() + (values.get(0) ?? 0)\n}\nprint ${f()}\n";
    const proc_ran = try runCounted(state.allocator(), in_proc, &.{});
    try testing.expectEqual(@as(u8, 0), proc_ran.status);
    try testing.expectEqualStrings("2\n", proc_ran.stdout);
}

fn expectDiagnostic(arena: std.mem.Allocator, source: []const u8, code: []const u8) !void {
    const result = try zxsh.prepare(arena, "rejected.xsh", source, .run);
    try testing.expect(result == .rejected);
    for (result.rejected.diagnostics) |diagnostic| {
        if (std.mem.eql(u8, diagnostic.code, code)) return;
    }
    return error.TestUnexpectedResult;
}

test "map comprehensions use the contextual value type without widening bound maps" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\let values: Map[Any] = {row.name: row.count for row in [{name: "first", count: 3}]}
        \\print values.get("first")?.require(Int)?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("3\n", ran.stdout);
    try expectDiagnostic(arena, "let values = {row.name: row.count for row in [{name: \"first\", count: 3}]}\nlet widened: Map[Any] = values\n", "check.type-mismatch");
}

test "Result.context does not retype a successful constructor" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectDiagnostic(arena, "proc f() -> Result[List[Any]] { Ok([7]).context(\"stage\") }\n", "check.type-mismatch");
    const ran = try runCounted(arena,
        \\proc f() -> Result[List[Any]] {
        \\  let items: List[Any] = [7]
        \\  Ok(items).context("stage")
        \\}
        \\print f()?.len()
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("1\n", ran.stdout);
}

test "typed Result functions accept their success value as a tail" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\error Fault = Bad
        \\pure checked(fail: Bool) -> Result[Str, Fault] {
        \\  if fail { return Err(.Bad()) }
        \\  "ok"
        \\}
        \\print ${checked(false)?}
        \\
    ;
    const ran = try runCounted(state.allocator(), source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("ok\n", ran.stdout);
    const invalid = "error Fault = Bad\npure invalid() -> Result[Str, Fault] { 3 }\n";
    switch (try zxsh.prepare(state.allocator(), "invalid.xsh", invalid, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expect(result.diagnostics.len != 0);
            try testing.expectEqualStrings("check.type-mismatch", result.diagnostics[0].code);
        },
    }
}

test "guarded wildcard match remains subject to exhaustiveness" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(), "let result = match 1 { _ if false => 2, else => 3 }\nprint ${result}\n", &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("3\n", ran.stdout);
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "let result = match 1 { _ if false => 2 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expect(result.diagnostics.len != 0);
            try testing.expectEqualStrings("check.match-value-exhaustive", result.diagnostics[0].code);
        },
    }
}

test "retry return transfers a value after cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\proc choose(flag: Bool) [] -> Int {
        \\  let result = retry [] {
        \\    let value = if flag { defer { print "cleanup" }; return 9 } else { 4 }
        \\    value
        \\  }
        \\  3
        \\}
        \\proc maybe() [] -> Str? {
        \\  let result = retry [] { let value = if true { return null } else { 2 }; value }
        \\  "no"
        \\}
        \\print ${choose(true)} ${choose(false)}
        \\assert maybe() == null
        \\proc escape() [io, error] -> Result[Str] {
        \\  let captured: Result[Int] = retry [] { defer { print "cleanup" }; return Ok("outer") }
        \\  Ok("after")
        \\}
        \\print ${escape()?}
        \\
    ;
    const ran = try runCounted(state.allocator(), source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("cleanup\n9 3\ncleanup\nouter\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const program = try zxsh.prepare(state.allocator(), "retry-return.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "retry catches stream failures and preserves return cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\proc mark(message: Str) [] { print $message }
        \\stream rows() [error] -> Stream[Int] {
        \\  defer mark("source cleanup")
        \\  yield 1
        \\  yield 2
        \\}
        \\proc choose() [error] -> Int {
        \\  retry [] {
        \\    rows() |> each { |number|
        \\      let selected = if true { defer mark("branch cleanup"); return 7 } else { 0 }
        \\      let _ = selected
        \\    }
        \\  }
        \\  0
        \\}
        \\print ${choose()}
        \\
    ;
    const ran = try runCounted(state.allocator(), source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("branch cleanup\nsource cleanup\n7\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const program = try zxsh.prepare(state.allocator(), "retry-stream.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });

    const failure_source =
        \\stream rows(text: Str) [error] -> Stream[Int] { let parsed = text.parse_int()?; yield parsed }
        \\let failed = retry [] { ctx "phase" { rows("bad") |> each { |n| let _ = n }; 5 } }
        \\match failed { Ok(value) => print "unexpected"; Err(error) => print $error.message }
        \\var attempts = 0
        \\let result = retry [0ms] {
        \\  attempts += 1
        \\  let input = if attempts == 1 { "bad" } else { "1" }
        \\  rows(input) |> each { |n| let _ = n }
        \\  attempts
        \\}
        \\print ${result?} ${attempts}
        \\
    ;
    const failed = try runCounted(state.allocator(), failure_source, &.{});
    try testing.expectEqual(@as(u8, 0), failed.status);
    try testing.expectEqualStrings("invalid integer `bad` (ctx: phase)\n2 2\n", failed.stdout);
    try testing.expectEqual(@as(u64, 0), failed.stats.live_bytes);
    const failure_program = try zxsh.prepare(state.allocator(), "retry-stream-failure.xsh", failure_source, .run);
    try testing.expect(failure_program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ failure_program, 0 });

    const typed = "stream rows() [error] -> Stream[Int] { let value = \"bad\".parse_int()?; yield value }\nlet result: Result[Int, Str] = retry [] { rows() |> each { |n| let _ = n }; 5 }\n";
    switch (try zxsh.prepare(state.allocator(), "typed-retry.xsh", typed, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expect(result.diagnostics.len != 0),
    }
    const fallible_cleanup = "proc bad() [error] -> Result[Unit] { let value = \"bad\".parse_int()?; Ok() }\nproc choose() [error] -> Int { let result = retry [] { defer bad(); 1 }; 0 }\n";
    switch (try zxsh.prepare(state.allocator(), "retry-cleanup.xsh", fallible_cleanup, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expect(result.diagnostics.len != 0),
    }
}

test "value loops preserve break values and cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\var visits = 0
        \\let found = loop {
        \\  visits += 1
        \\  if visits < 3 { continue }
        \\  defer { print "cleanup" }
        \\  break visits
        \\}
        \\let other = loop {
        \\  var inner = 0
        \\  while inner < 2 { inner += 1; if inner == 1 { continue }; break }
        \\  break inner + 8
        \\}
        \\let text = loop { let copy = f"value {found}"; break copy }
        \\print ${found} ${other} ${text}
        \\
    ;
    const ran = try runCounted(state.allocator(), source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("cleanup\n3 10 value 3\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const program = try zxsh.prepare(state.allocator(), "value-loop.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    const invalid = "let result = loop { if true { break 1 }; break \"wrong\" }\n";
    switch (try zxsh.prepare(state.allocator(), "t.xsh", invalid, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            var found = false;
            for (result.diagnostics) |diagnostic| if (std.mem.eql(u8, diagnostic.code, "check.type-mismatch")) {
                found = true;
            };
            try testing.expect(found);
        },
    }
}

test "pipeline value blocks keep local loops and materialized results" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\let values = [0] |> map { |_|
        \\  var total = 0
        \\  for number in [1, 2, 3] {
        \\    let item = if number == 2 { continue } else { number }
        \\    total += item
        \\  }
        \\  total
        \\}
        \\let sorted = [2, 1] |> sort-by { |number| let key = number; key } |> collect()
        \\let dropped = sorted |> drop(1)
        \\let negative = sorted |> drop(-1)
        \\let beyond = sorted |> drop(9)
        \\let grouped = [1, 2] |> reduce-by(sum: true) { |number|
        \\  let key = "all"
        \\  if number == 1 { {key, value: number} } else { {key, value: number} }
        \\}
        \\print ${values.get(0)?} ${dropped.get(0)?} ${negative.len()} ${beyond.len()} ${grouped.get("all") ?? 0}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("4 2 2 0 3\n", ran.stdout);
    const invalid = "for n in [1] { [n] |> each { |item| continue } }\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", invalid, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            var found = false;
            for (result.diagnostics) |diagnostic| if (std.mem.eql(u8, diagnostic.code, "check.loop-control")) {
                found = true;
            };
            try testing.expect(found);
        },
    }
}

test "value branches preserve control transfer and cleanup" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\proc choose(flag: Bool) [io] -> Int {
        \\  let value = if flag { defer { print "return cleanup" }; return 7 } else { 4 }
        \\  value + 1
        \\}
        \\print ${choose(true)}
        \\print ${choose(false)}
        \\var visits = 0
        \\for number in [1, 2, 3, 4] {
        \\  let chosen = if number == 2 { defer { print "continue cleanup" }; continue } else { number }
        \\  let other = if number == 4 { 1 } else { chosen }
        \\  visits += other
        \\}
        \\print ${visits}
        \\proc choose_else(flag: Bool) [] -> Int {
        \\  let value = if flag { 4 } else { return 7 }
        \\  value + 1
        \\}
        \\print ${choose_else(true)}
        \\print ${choose_else(false)}
        \\var total = 0
        \\for number in [1, 2, 3] {
        \\  let chosen = if number == 3 { break } else { number }
        \\  total += chosen
        \\}
        \\print ${total}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("return cleanup\n7\n5\ncontinue cleanup\n5\n5\n7\n3\n", ran.stdout);

    const both_transfer = "proc f(flag: Bool) [] -> Int { let x = if flag { return 1 } else { return 2 }; x }\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", both_transfer, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expect(result.diagnostics.len != 0),
    }
}

test "callback loop control reports only the originating diagnostic" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const sources = [_][]const u8{
        "for n in [1] { [n] |> each { |item| let x = if true { if item == 1 { continue } else { item } } else { 0 }; let _ = x } }\n",
        "for n in [1] { [n] |> each { |item| let x = if true { if item == 1 { break } else { item } } else { 0 }; let _ = x } }\n",
    };
    for (sources) |source| switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
            try testing.expectEqualStrings("check.loop-control", result.diagnostics[0].code);
        },
    };
}


test "regex.compile aborts as unsupported on a pattern only over the engine's limits" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{ "a{100001}", "(a{1000}){1000}" }) |pattern| {
        const ran = try runCounted(arena, try std.fmt.allocPrint(arena, "let r = regex.compile(\"{s}\")\nprint \"reached\"\n", .{pattern}), &.{});
        try testing.expectEqual(@as(u8, 2), ran.status);
        try testing.expectEqualStrings("", ran.stdout);
        try testing.expect(std.mem.indexOf(u8, ran.stderr, "err[zxsh.unsupported]: this regex pattern is not supported by zxsh yet") != null);
    }
}

test "run passes a standalone Path as raw argv bytes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\let path = b"file\xff" as Path
        \\let out = run.bytes /usr/bin/printf "%s" $path
        \\assert out == b"file\xff"
        \\print ${path.display()}
        \\print $path
        \\eprint $path
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("file�\nfile�\n", ran.stdout);
    try testing.expectEqualStrings("file�\n", ran.stderr);
}

test "Linux UDP sockets preserve datagram length and source address" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\let c = linux.net_constants()
        \\let receiver = linux.socket(c.AF_INET, c.SOCK_DGRAM)?
        \\defer unix.close_fd(receiver)
        \\linux.bind(receiver, {family: "inet", address: "127.0.0.1", port: 0})?
        \\let dest = linux.getsockname(receiver)?
        \\let sender = linux.socket(c.AF_INET, c.SOCK_DGRAM)?
        \\defer unix.close_fd(sender)
        \\assert linux.sendto(sender, b"hello", dest.raw)? == 5
        \\let message = linux.recvfrom(receiver, 2, c.MSG_DONTWAIT)?
        \\assert message.data == b"he"
        \\assert message.size == 5
        \\assert message.address.address == "127.0.0.1"
        \\assert message.address.port > 0
        \\assert linux.sendto(sender, b"", dest.raw)? == 0
        \\assert linux.recvfrom(receiver, 2, c.MSG_DONTWAIT)?.data == b""
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "run splices a NonEmpty list of argv items" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\let words = [p"/bin/echo", p"hi"].require(NonEmpty[Path])?
        \\let more = [p"/bin/cat"].require(NonEmpty[Path])?
        \\let piped = run.text @words | run @more
        \\assert piped == "hi\n"
        \\let alone = run.text @words
        \\assert alone == "hi\n"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "reading a listening Unix socket reports ENXIO" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const source = try std.fmt.allocPrint(arena,
        \\let c = linux.net_constants()
        \\let socket = linux.socket(c.AF_UNIX, c.SOCK_STREAM)?
        \\defer unix.close_fd(socket)
        \\linux.bind(socket, {{family: "unix", address: "{s}/sock"}})
        \\linux.listen(socket, 1)
        \\if let Err(failure) = p"{s}/sock".read_text() {{
        \\  assert failure.errno == 6
        \\  assert "{s}/sock: No such device or address (os error 6)" in failure.message
        \\}} else {{
        \\  assert false
        \\}}
        \\
    , .{ root, root, root });
    const ran = try runCounted(arena, source, &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "assertion reports show Bytes operands as Rust's byte lists" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(), "let b = b\"ab\"\nassert b == b\"b\"\n", &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "left: [97, 98]\nright: [98]\n") != null);
}

test "Linux nice returns EACCES for an unprivileged priority increase" {
    if (@import("builtin").os.tag != .linux or std.c.geteuid() == 0) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\if let Err(failure) = process.nice(-40) {
        \\  assert failure.errno == 13
        \\} else {
        \\  assert process.priority()? == -20
        \\}
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux sysctl_get returns the file contents without trailing whitespace" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\let text = linux.sysctl_get("fs.nr_open")?
        \\assert text == text.trim()
        \\assert text.parse_int_decimal()? > 0
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

/// Prepares and runs `text` with `env` as its whole environment, counting
/// what the run allocates. The test allocator also fails the test on a leak.
fn runCounted(arena: std.mem.Allocator, text: []const u8, env: []const [2][]const u8) !Ran {
    return runCountedWithHeap(arena, text, env, testing.allocator);
}

fn runCountedWithHeap(arena: std.mem.Allocator, text: []const u8, env: []const [2][]const u8, heap: std.mem.Allocator) !Ran {
    const p = switch (try zxsh.prepare(arena, "t.xsh", text, .run)) {
        .program => |p| p,
        .rejected => |r| {
            for (r.diagnostics) |d| std.debug.print("unexpected diagnostic {s}: {s}\n", .{ d.code, d.message });
            return error.TestUnexpectedResult;
        },
    };
    var map: std.process.Environ.Map = .init(arena);
    for (env) |pair| try map.put(pair[0], pair[1]);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var stats: zxsh.eval.Stats = .{};
    const status = try zxsh.eval.run(arena, .{
        .gpa = heap,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &map,
        .source = p.source,
        .stats = &stats,
    }, p.ir);
    return .{ .status = status, .stdout = out.written(), .stderr = err.written(), .stats = stats };
}

test "context escape checks precede local list writes and preserve deferred reads" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const prefix =
        \\stream rows() [] -> Stream[Int] { yield 1 }
        \\proc local() [env, error, io] {
        \\  var items: List[List[Any]] = [[]]
        \\  defer { print ${items[0].len()} }
        \\  let ignored = env ({XSH_TEST: "inner"}) {
        \\    let live: Any = rows()
        \\    var inside: List[Any] = []
        \\    if true { inside += [live] }
        \\    items[0] +=
    ;
    const suffix =
        \\
        \\    7
        \\  }
        \\}
        \\local()
        \\
    ;
    const escaped = try runCounted(state.allocator(), prefix ++ " [live]" ++ suffix, &.{});
    try testing.expectEqual(@as(u8, 3), escaped.status);
    try testing.expect(std.mem.indexOf(u8, escaped.stderr, "context-scope-escape") != null);
    try testing.expect(std.mem.indexOf(u8, escaped.stderr, "t.xsh:9:5-10:1") != null);
    try testing.expectEqualStrings("0\n", escaped.stdout);
    try testing.expectEqual(@as(u64, 0), escaped.stats.live_bytes);
    const safe = try runCounted(state.allocator(), prefix ++ " [inside.len()]" ++ suffix, &.{});
    try testing.expectEqual(@as(u8, 0), safe.status);
    try testing.expectEqualStrings("1\n", safe.stdout);
    try testing.expectEqual(@as(u64, 0), safe.stats.live_bytes);
}

test "unavailable entry metadata is neither an optional null nor an extra field" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a.txt", .data = "" });
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", state.allocator());
    const ran = try runCounted(state.allocator(),
        \\type Maybe = {size: Int?}
        \\type EntryName = {name: Str}
        \\let root = env.get("INPUT")? as Path
        \\let entry = fs.children(root, stat: false, ordered: true)? |> first()?
        \\print ${entry.require_stripped(EntryName)?.name}
        \\match entry.require(Maybe) { Ok(_) => print bad; Err(e) => print $e.message }
        \\match entry.require_exact(EntryName) { Ok(_) => print bad; Err(e) => print $e.message }
        \\
    , &.{.{ "INPUT", root }});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings(
        \\a.txt
        \\filesystem entry field `size` requires stat=true; this entry was created with stat=false
        \\schema check failed at ext: unexpected field ext
        \\
    , ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

/// tests/fixtures/runtime/list-append-scaling.xsh at the compatibility target.
const list_append_scaling =
    \\# The harness varies the size to guard repeated list compound-assignment accumulation traffic.
    \\proc main() [env, error, io] {
    \\  let size = env.int("XSH_LIST_APPEND_SIZE", 128)?
    \\  var items: List[Int] = []
    \\  var index = 0
    \\  while index < size {
    \\    items += [index]
    \\    index += 1
    \\  }
    \\  print f"{items.len()} {items.get(size - 1)?}"
    \\}
    \\
;

test "local Str compound append has linear allocation traffic and preserves aliases" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\proc main() [io, env, error] {
        \\  let size = env.int("SIZE", 128)?
        \\  var padding = ""
        \\  for _ in range(size) { padding += " " }
        \\  let alias = padding
        \\  padding += "x"
        \\  assert alias.byte_len() == size
        \\  assert !alias.ends_with("x")
        \\  assert padding.byte_len() == size + 1
        \\  assert padding.ends_with("x")
        \\  padding += padding
        \\  assert padding.byte_len() == 2 * (size + 1)
        \\}
        \\
    ;
    const small = try runCounted(state.allocator(), source, &.{.{ "SIZE", "1024" }});
    const large = try runCounted(state.allocator(), source, &.{.{ "SIZE", "8192" }});
    try testing.expectEqual(@as(u8, 0), small.status);
    try testing.expectEqual(@as(u8, 0), large.status);
    try testing.expectEqual(@as(u64, 0), large.stats.live_bytes);
    try testing.expect(large.stats.allocated_bytes < small.stats.allocated_bytes * 12);
}

test "appending to a list held once grows it in place: traffic is linear in its length" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var bytes: [3]u64 = undefined;
    for ([_]u32{ 128, 1024, 8192 }, &bytes) |size, *allocated| {
        const text = try std.fmt.allocPrint(arena, "{d}", .{size});
        const ran = try runCounted(arena, list_append_scaling, &.{.{ "XSH_LIST_APPEND_SIZE", text }});
        try testing.expectEqual(@as(u8, 0), ran.status);
        try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d} {d}\n", .{ size, size - 1 }), ran.stdout);
        try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
        try testing.expectEqual(ran.stats.allocations, ran.stats.frees);
        allocated.* = ran.stats.allocated_bytes;
    }
    // Eight times the items: linear traffic is about eight times the bytes,
    // copying the list on every append about sixty-four.
    try testing.expect(bytes[1] < bytes[0] * 12);
    try testing.expect(bytes[2] < bytes[1] * 12);
}

test "indexed list append preserves aliases and grows with linear allocation traffic" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\proc main() [env, error] {
        \\  let size = env.int("XSH_LIST_APPEND_SIZE", 128)?
        \\  var buckets: List[List[Int]] = [[-1], []]
        \\  let old_bucket = buckets[0]
        \\  let old_buckets = buckets
        \\  for i in range(size) {
        \\    buckets[0] += [i]
        \\  }
        \\  assert old_bucket == [-1]
        \\  assert old_buckets == [[-1], []]
        \\  assert buckets[0].len() == size + 1
        \\  assert buckets[0][size] == size - 1
        \\}
    ;
    const small = try runCounted(arena, source, &.{.{ "XSH_LIST_APPEND_SIZE", "128" }});
    const large = try runCounted(arena, source, &.{.{ "XSH_LIST_APPEND_SIZE", "1024" }});
    try testing.expectEqual(@as(u8, 0), small.status);
    try testing.expectEqual(@as(u8, 0), large.status);
    try testing.expectEqual(@as(u64, 0), large.stats.live_bytes);
    try testing.expect(large.stats.allocated_bytes < small.stats.allocated_bytes * 12);
}

test "values are released on overwrite, return, alias drop and scope exit" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\proc build(n: Int) -> List[Int] {
        \\  var xs: List[Int] = []
        \\  var i = 0
        \\  while i < n {
        \\    xs += [i]
        \\    i += 1
        \\  }
        \\  xs
        \\}
        \\var a = build(3)
        \\let alias = a
        \\a += [9]
        \\a = build(2)
        \\var s = "x"
        \\var k = 0
        \\while k < 3 {
        \\  s = s + f"{k}"
        \\  k += 1
        \\}
        \\print f"{a.len()} {alias.len()} {alias.get(2)?} {s}"
        \\
    ;
    const ran = try runCounted(arena, text, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("2 3 2 x012\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "a size literal in a constant Int list uses the annotated type" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\const sizes: List[Int] = [1MiB, 2]
        \\var left = sizes[0]
        \\left = left - 8MiB
        \\print ${left}
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("-7340032\n", ran.stdout);
}

test "nested constants share record types and values" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var source: std.Io.Writer.Allocating = .init(arena);
    try source.writer.writeAll("const leaf = {item: 5}\n");
    var parent: []const u8 = "leaf";
    const levels = 14;
    for (0..levels) |index| {
        const name = try std.fmt.allocPrint(arena, "level_{d}", .{index});
        try source.writer.print("const {s} = {{left: {s}, right: {s}}}\n", .{ name, parent, parent });
        parent = name;
    }
    try source.writer.print("print ${s}", .{parent});
    for (0..levels) |_| try source.writer.writeAll(".left");
    try source.writer.writeAll(".item\n");

    const ran = try runCounted(arena, source.written(), &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("5\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "a failed run releases every value it held" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\proc main() {
        \\  var items: List[Str] = ["a"]
        \\  let alias = items
        \\  items += [f"{alias.len()}"]
        \\  let missing = items.get(5)?
        \\}
        \\
    ;
    const ran = try runCounted(arena, text, &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "strings a loop overwrites do not accumulate" {
    var heap = test_heap.init();
    defer _ = heap.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var peaks: [2]u64 = undefined;
    for ([_]u32{ 100, 10_000 }, &peaks) |count, *peak| {
        const text = try std.fmt.allocPrint(arena,
            \\var s = ""
            \\var k = 0
            \\while k < {d} {{
            \\  s = f"item {{k}}"
            \\  k += 1
            \\}}
            \\print $s
            \\
        , .{count});
        const ran = try runCountedWithHeap(arena, text, &.{}, heap.allocator());
        try testing.expectEqual(@as(u8, 0), ran.status);
        peak.* = ran.stats.peak_live_bytes;
    }
    // A longer count makes slightly longer strings; keeping every one
    // would make the peak grow a hundredfold.
    try testing.expect(peaks[1] < peaks[0] * 2);
}

test "discarded failures do not accumulate" {
    var heap = test_heap.init();
    defer _ = heap.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var peaks: [2]u64 = undefined;
    for ([_]u32{ 100, 10_000 }, &peaks) |count, *peak| {
        const text = try std.fmt.allocPrint(arena,
            \\proc leaf(n: Int) -> Result[Unit] {{ return error.fail(f"failure {{n}}") }}
            \\proc wrapper(n: Int) -> Result[Unit] {{ leaf(n)? }}
            \\var k = 0
            \\while k < {d} {{
            \\  let _ = error.fail(f"failure {{k}}")
            \\  let _ = wrapper(k)
            \\  k += 1
            \\}}
            \\
        , .{count});
        const ran = try runCountedWithHeap(arena, text, &.{}, heap.allocator());
        try testing.expectEqual(@as(u8, 0), ran.status);
        try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
        peak.* = ran.stats.peak_live_bytes;
    }
    try testing.expect(peaks[1] < peaks[0] * 2);
}

test "a propagated failure releases its owned envelope" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\proc leaf(n: Int) -> Result[Unit] { return error.fail(f"failure {n}") }
        \\proc wrapper(n: Int) -> Result[Unit] { leaf(n)? }
        \\wrapper(7)?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try testing.expectEqual(ran.stats.allocations, ran.stats.frees);
}

test "the verifier refuses malformed list and environment instructions" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, list_append_scaling);
    // Function 1 is `main`.
    {
        var m = try Mutable.init(arena, p);
        const extend = m.find(1, .list_extend);
        m.code[extend].b = m.code[m.find(1, .env_int)].a;
        try expectRejected(arena, m.program(), "bad list_extend");
    }
    {
        // `[index]`, the list each iteration appends, gets a Str item.
        var m = try Mutable.init(arena, p);
        const appended = m.code[m.find(1, .list_extend)].b;
        const range = m.functions[1].code;
        const new = for (m.code[range.start..range.end()]) |inst| {
            if (inst.op == .list_new and inst.a == appended) break inst;
        } else unreachable;
        m.extra[new.b + 1] = m.code[m.find(1, .display)].a;
        try expectRejected(arena, m.program(), "list_new item of the wrong type");
    }
    {
        var m = try Mutable.init(arena, p);
        var short = m.program();
        short.spans = p.spans[0..m.code[m.find(1, .env_int)].span + 1];
        try expectRejected(arena, short, "pair of spans");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[1].kind = .pure;
        try expectRejected(arena, m.program(), "pure function");
    }
}

test "redirected statement pipelines stream bytes, resolve destinations and propagate failures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const script =
        \\let output = p"space name"
        \\run printf "abc" | run tr a-z A-Z > output
        \\run printf "def" | run cat >> $output
        \\assert output.read_bytes()? == b"ABCdef"
        \\run yes | run head -n 1 | run cat > unbound
        \\assert p"unbound".read_text()? == "y\n"
        \\if false { run false | run cat > output }
        \\assert output.read_bytes()? == b"ABCdef"
        \\proc write_pipe(path: Path) { run printf "done" | run cat > path }
        \\write_pipe(output)
        \\assert output.read_text()? == "done"
    ;
    for ([_]struct { source: []const u8, failure: ?[]const u8 }{
        .{ .source = script, .failure = null },
        .{ .source = "run false | run cat > result", .failure = "pipeline segment 0" },
        .{ .source = "run true | run false > result", .failure = "pipeline segment 1" },
        .{ .source = "run yes | run cat > p\"missing/out\"", .failure = "redirection" },
    }) |case| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "pipe.xsh", .data = try std.mem.concat(arena, u8, &.{ case.source, "\nprint \"after\"\n" }) });
        const result = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "pipe.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        if (case.failure) |message| {
            try testing.expectEqual(std.process.Child.Term{ .exited = 3 }, result.term);
            try testing.expect(std.mem.indexOf(u8, result.stderr, message) != null);
            try testing.expectEqualStrings("", result.stdout);
        } else {
            try testing.expectEqualStrings("", result.stderr);
            try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
            try testing.expectEqualStrings("after\n", result.stdout);
        }
    }
    try expectFirstCode(arena, "run true | run cat\n", "zxsh.unsupported");
    try expectFirstCode(arena, "run true > first | run cat > last\n", "zxsh.unsupported");
    try expectFirstCode(arena, "run true | cat > last\n", "parse.pipeline-run");
    try expectFirstCode(arena, "let n = 3\nrun true | run cat > $n\n", "check.type-mismatch");
    try expectFirstCode(arena, "let values = [1,2]\nrun true | run cat > values\n", "zxsh.unsupported");
    try expectFirstCode(arena, "run true | run cat > $missing\n", "check.unresolved-name");
}

test "captured run pipelines stream bytes and collect all stage stderr" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let producer = ["yes", "abcdef"]
        \\let count = run.text --accept=[0, 141] @producer | run head -c 11 | run wc -c
        \\assert count.trim() == "11"
        \\let captured = run.capture --bytes sh -c "printf ab; printf first >&2" | run sh -c "cat; printf second >&2; exit 7"
        \\assert captured.stdout == b"ab"
        \\assert captured.stderr == b"firstsecond"
        \\assert captured.status.exited_with(7)
    , &.{.{ "PATH", "/usr/bin:/bin" }});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "run and byte pipelines preserve the supplied argv zero after resolving the executable" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let direct = run.text sh -c "printf '%s' \"$0\""
        \\let piped = run.text sh -c "printf '%s' \"$0\"" | run cat
        \\assert direct == "sh"
        \\assert piped == "sh"
    , &.{.{ "PATH", "/usr/bin:/bin" }});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "captured run pipelines accept NonEmpty argv splices" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let producer: NonEmpty[Path] = [p"/bin/echo", p"abc"]
        \\let consumer: NonEmpty[Path] = [p"/bin/cat"]
        \\let text = run.text @producer | run @consumer
        \\assert text.trim() == "abc"
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "command propagation after a splice belongs to the enclosing command" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try zxsh.prepare(arena, "spawn.xsh",
        \\proc words() -> Result[List[Str]] { Ok(["/bin/true"]) }
        \\let first = spawn run @(["/bin/sh", "-c",
        \\  "exit 0"]) ?
        \\assert (wait first?).exited_with(0)
        \\let second = spawn run @(words()?)?
        \\assert (wait second?).exited_with(0)
        \\let text = run.text @(["/bin/echo", "two words"]) ?
        \\assert text.trim() == "two words"
        \\run @(["/bin/true"])?
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
    try expectFirstCode(arena, "let child = spawn run @([\"/bin/true\"])\nlet status = wait child?\n", "check.wait-target");
    try expectFirstCode(arena, "let child = spawn run @(\"abc\") ?\n", "check.splice-target");
    try expectFirstCode(arena, "let child = spawn run @(([\"/bin/true\"])) ?\n", "check.redundant-parens");
}

test "try runs proc calls and spawn argv splices before exit" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "spawn.xsh",
        \\proc stop(code: Int) [io] -> Int { print reached; code }
        \\let argv = ["/bin/sh", "-c"]
        \\let tail = ["test \"\$1\" = 'two words'", "sh", "two words"]
        \\let _: Result[Unit] = try {
        \\  let child = spawn run @argv @tail ?
        \\  let status = wait child?
        \\  assert status.exited_with(0)
        \\  exit stop(7)
        \\}
        \\exit 8
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 7);
}

test "try captures a process status" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "try-status.xsh",
        \\let command = process.command_argv("/bin/sh", ["sh", "-c", "exit 7"])
        \\let ran = try { process.run(command)? }
        \\match ran {
        \\  Ok(status) => assert status.exited_with(7)
        \\  Err(_) => assert false
        \\}
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
}

test "environment maps and records apply to scopes and are restored afterward" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "env-map.xsh",
        \\let overlay: Map[Str] = {ZXSH_SCOPE_PROBE: "inner", ZXSH_CHILD_PROBE: "child"}
        \\env (overlay) {
        \\  assert env.get_or("ZXSH_SCOPE_PROBE", "")? == "inner"
        \\  assert env.get_or("ZXSH_CHILD_PROBE", "")? == "child"
        \\}?
        \\assert env.get_or("ZXSH_SCOPE_PROBE", "")? == ""
        \\let record = {ZXSH_SCOPE_PROBE: "record"}
        \\env (record) { assert env.get_or("ZXSH_SCOPE_PROBE", "")? == "record" }?
        \\assert env.get_or("ZXSH_SCOPE_PROBE", "")? == ""
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
}

test "install honors named options and executable checks follow symlinks" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "install.xsh",
        \\tempdir dir {
        \\  let source = fp"{dir}/source"
        \\  let target = fp"{dir}/sub/target"
        \\  let link = fp"{dir}/link"
        \\  source.write("first")?
        \\  fs.install(source, target, 0o755, parents: true)?
        \\  assert target.executable()?
        \\  assert target.read_text()? == "first"
        \\  assert fs.install(source, target, 0o644) is Err(_)
        \\  source.write("second")?
        \\  fs.install(source, target, 0o644, overwrite: true)?
        \\  assert !target.executable()?
        \\  assert target.read_text()? == "second"
        \\  link.symlink(to: target)?
        \\  assert !link.executable()?
        \\  assert fs.install(source, link, 0o755, overwrite: true) is Err(_)
        \\  target.remove()?
        \\  assert !link.executable()?
        \\  assert target.executable() is Err(_)
        \\}?
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
}

test "Path.exists follows symlinks and returns false for absent targets and loops" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "path-exists.xsh",
        \\tempdir dir {
        \\  let target = fp"{dir}/target"
        \\  let link = fp"{dir}/link"
        \\  let cycle = fp"{dir}/loop"
        \\  link.symlink(to: target)?
        \\  cycle.symlink(to: cycle)?
        \\  assert !link.exists()?
        \\  assert !cycle.exists()?
        \\  assert fs.stat(link, follow_symlinks: false)?.kind == "symlink"
        \\  target.write("present")?
        \\  assert link.exists()?
        \\}?
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
}

test "Path.du counts logical sizes without following symbolic links" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\tempdir root {
        \\  let sub = fp"{root}/sub"
        \\  sub.mkdir()?
        \\  let file = fp"{sub}/file"
        \\  file.write("payload")?
        \\  let link = fp"{root}/link"
        \\  link.symlink(to: root)?
        \\  let link_size = fs.stat(link, follow_symlinks: false)?.size
        \\  assert link.du()? == link_size
        \\  assert file.du()? == 7
        \\  assert root.du()? == fs.stat(root)?.size + fs.stat(sub)?.size + 7 + link_size
        \\  assert fp"{root}/missing".du() is Err(_)
        \\}?
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "nested match arms complete the enclosing Result" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "nested-match.xsh",
        \\type Answer = {code: Int}
        \\proc recover(input: Result[Int, Error]) [error] -> Result[Answer, Error] {
        \\  match input {
        \\    Ok(code) => Answer(code: code)
        \\    Err(cause) => match cause {
        \\      AssertionError.Failed {..} => Answer(code: 7)
        \\      else => { Err(cause) }
        \\    }
        \\  }
        \\}
        \\let input: Result[Int, Error] = try { assert false; 0 }
        \\let recovered = recover(input)?
        \\assert recovered.code == 7
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
}

test "process.parent_pid returns the host parent as a fallible process observation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\proc read() [process] -> Result[Int, Error] { process.parent_pid() }
        \\let parent = read()?
        \\assert parent == process.parent_pid()?
        \\print $parent
    ;
    const ran = try runCounted(arena, source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}\n", .{std.c.getppid()}), ran.stdout);
    const program = try zxsh.prepare(arena, "parent.xsh", source, .run);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "process.parent_pid checks the effect, argument list and Result type" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectDiagnostic(arena, "pure read() -> Result[Int, Error] { process.parent_pid() }\n", "check.pure-effect");
    try expectDiagnostic(arena, "proc read() [error] -> Result[Int, Error] { process.parent_pid() }\n", "check.effect-violation");
    try expectDiagnostic(arena, "let _ = process.parent_pid(1)\n", "check.arity");
    try expectDiagnostic(arena, "let _ = process.parent_pid(pid: 1)\n", "check.arity");
    try expectDiagnostic(arena, "let _: Int = process.parent_pid()\n", "check.type-mismatch");
    try expectDiagnostic(arena, "let _: Result[Str, Error] = process.parent_pid()\n", "check.type-mismatch");
    try expectDiagnostic(arena, "let _: Result[Int, ProcessError] = process.parent_pid()\n", "check.type-mismatch");
}

test "the verifier rejects forged process.parent_pid arguments and result slots" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var m = try Mutable.init(arena, try prepared(arena, "let _ = process.parent_pid()\n"));
    const call = m.code[m.find(0, .host_call)];
    m.slot_types[m.functions[0].slots.start + call.a] = .int;
    try expectRejected(arena, m.program(), "bad host call result");
    var extra = try Mutable.init(arena, try prepared(arena, "let _ = process.group_id(1)\n"));
    extra.code[extra.find(0, .host_call)].c = call.c;
    try expectRejected(arena, extra.program(), "bad host call arity");
}

test "typed causes render nominal process identity through cleanup and translation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const script =
        \\error OuterError = Failed(message: Str)
        \\proc cleanup(original: ProcessError) -> Result[Unit, ProcessError] {
        \\  Err(original, cause: OuterError.Failed(message: "cleanup cause"))
        \\}
        \\let r: Result[Unit, ProcessError] = try { run /bin/sh -c "exit 7" }
        \\if let Err(original) = r {
        \\  print (original.kind)
        \\
    ;
    const outer = try runCounted(arena, script ++
        \\  let captured: Result[Unit, ProcessError] = try {
        \\    defer cleanup(original)?
        \\    print "body completed"
        \\  }
        \\  captured?
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), outer.status);
    try testing.expectEqualStrings("nonzero-exit\nbody completed\n", outer.stdout);
    try testing.expect(std.mem.startsWith(u8, outer.stderr, "err: ProcessError.NonzeroExit: "));
    try testing.expect(std.mem.indexOf(u8, outer.stderr, " [exit 7] at \"t.xsh:5:") != null);
    try testing.expect(std.mem.indexOf(u8, outer.stderr, "\ncaused by: OuterError.Failed: \"cleanup cause\"\nat t.xsh:") != null);

    const inner = try runCounted(arena, script ++
        \\  let translated = Err(OuterError.Failed(message: "translated"), cause: original)
        \\  translated?
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), inner.status);
    try testing.expect(std.mem.startsWith(u8, inner.stderr, "err: OuterError.Failed: \"translated\"\n"));
    try testing.expect(std.mem.indexOf(u8, inner.stderr, "\ncaused by: ProcessError.NonzeroExit: ") != null);
    try testing.expect(std.mem.indexOf(u8, inner.stderr, " [exit 7] at \"t.xsh:5:") != null);
}

test "process.run propagates typed policy failures with the rejected status" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "process-policy.xsh",
        \\proc launch(command: Command) [process, error] -> Result[Status, ProcessError] {
        \\  let status = process.run(command)?
        \\  Ok(status)
        \\}
        \\let plan = process.command_argv("/bin/sh", ["sh", "-c", "exit 7"], accept: [0])
        \\if let Err(problem) = launch(plan) {
        \\  assert problem.kind == "unexpected-exit"
        \\  match problem {
        \\    ProcessError.UnexpectedExit {status: child} => {
        \\      guard child != null else { exit 99 }
        \\      assert child.exited_with(7)
        \\    }
        \\    else => exit 98
        \\  }
        \\} else { exit 97 }
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
}

test "process.run owns redirection errors across matches and allocation failures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "process-redirection.xsh",
        \\let plan = process.command_argv("/bin/true", ["true"], stdout: p"/dev/null/out")
        \\if let Err(problem) = process.run(plan) {
        \\  assert problem.kind == "redirection"
        \\  match problem {
        \\    ProcessError.Redirection {message: text, status: child} => {
        \\      assert child == null
        \\      assert text == problem.message
        \\    }
        \\    else => exit 98
        \\  }
        \\} else { exit 97 }
    , .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "ProcessError retains a noncanonical kind through spawn and recovery" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "process-kind.xsh",
        \\if let Err(problem) = spawn run /dev/null {
        \\  assert problem.kind == "not-executable"
        \\} else { exit 98 }
        \\let outcome: Result[Unit, ProcessError] = try { run /dev/null }
        \\if let Err(problem) = outcome {
        \\  assert problem.kind == "not-executable"
        \\} else { exit 97 }
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
}

test "process.run recovery can be stored in an optional broad result" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "process-store.xsh",
        \\var outcome: Result[Status, Error]? = null
        \\let ran = try { process.run(process.command_argv("/bin/true", ["true"]))? }
        \\outcome = ran
        \\assert outcome != null
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
    try expectDiagnostic(state.allocator(),
        \\var outcome: Result[Int, Error]? = null
        \\outcome = process.run(process.command_argv("true", ["true"]))
    , "check.type-mismatch");
}

test "process.run rejects unguarded status and incompatible propagation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    try expectDiagnostic(state.allocator(),
        \\let outcome = process.run(process.command_argv("true", ["true"]))
        \\if let Err(problem) = outcome { let _ = problem.status }
    , "check.unknown-field");
    try expectDiagnostic(state.allocator(),
        \\proc wrong(plan: Command) [process, error] -> Result[Status, Str] {
        \\  let status = process.run(plan)?
        \\  Ok(status)
        \\}
    , "check.try-error");
}

test "the verifier requires process.run to produce the checked ProcessError layout" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena, "let _ = process.run(process.command_argv(\"true\", [\"true\"]))\n");
    var m = try Mutable.init(arena, p);
    const run = &m.code[m.find(0, .process_run)];
    run.d = 1;
    try expectRejected(arena, m.program(), "bad process operation");
    run.d = ir.none;
    const descs = try arena.dupe(types.RuntimeDesc, p.types);
    m.base.types = descs;
    const result = &descs[@intFromEnum(m.slot_types[m.functions[0].slots.start + run.a])];
    const original = result.typed_result;
    result.* = .{ .result = .process_status };
    try expectRejected(arena, m.program(), "bad process operation");
    result.* = .{ .typed_result = original };
    result.typed_result.failure = .str;
    try expectRejected(arena, m.program(), "bad process operation");
    result.typed_result = original;
    result.typed_result.item = .int;
    try expectRejected(arena, m.program(), "bad process operation");
    result.typed_result = original;
    const family = &descs[@intFromEnum(original.failure)].error_family;
    const variants = try arena.dupe(types.ErrorVariant, family.variants);
    family.variants = variants;
    const original_variant = variants[0];
    variants[0].fields = original_variant.fields[0..1];
    try expectRejected(arena, m.program(), "invalid ProcessError fields");
    variants[0].fields = &.{ .{ .name = "message", .ty = .str }, .{ .name = "status", .ty = .str } };
    try expectRejected(arena, m.program(), "invalid ProcessError fields");
    variants[0] = original_variant;
    variants[0].facets = &.{"Timeout"};
    try expectRejected(arena, m.program(), "invalid ProcessError facet");
    family.variants = variants[1..];
    try expectRejected(arena, m.program(), "invalid ProcessError variants");
}

test "a recovered process timeout matches its qualified error variant" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "timeout-pattern.xsh",
        \\let command = process.command_argv("/bin/sleep", ["sleep", "1"], timeout: 25ms)
        \\let ran = try { process.run(command)? }
        \\match ran {
        \\  Ok(_) => assert false
        \\  Err(cause) => assert match cause {
        \\    ProcessError.Timeout {..} => true
        \\    else => false
        \\  }
        \\}
    , .run);
    try testing.expect(program == .program);
    try runUnderAllocator(testing.allocator, program, 0);
}

test "spawn releases the handle and its operands after allocation failures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "spawn.xsh",
        \\let data = bytes.concat([b"payload", b"\n"])
        \\let child = spawn run --accept=[7] SPAWN_TEST=child /bin/sh -c "read line; test \"\$line\" = payload && test \"\$SPAWN_TEST\" = child && exit 7" < $data ?
        \\let status = wait child?
        \\assert status.exited_with(7)
        \\
    , .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

fn runUnderAllocator(gpa: std.mem.Allocator, p: zxsh.Prepared, expected_status: u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var map: std.process.Environ.Map = .init(arena_state.allocator());
    try map.put("XSH_LIST_APPEND_SIZE", "16");
    var out: std.Io.Writer.Allocating = .init(arena_state.allocator());
    var err: std.Io.Writer.Allocating = .init(arena_state.allocator());
    const status = try zxsh.eval.run(arena_state.allocator(), .{
        .gpa = gpa,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &map,
        .source = p.program.source,
    }, p.program.ir);
    try testing.expectEqual(expected_status, status);
}

test "text adapters release allocations on failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "t.xsh",
        \\let fields = "a,b,c".fields(",")
        \\let wrapped = "one two three".wrap(4)
        \\let changed = "éé bb".translate("é", "x").squeeze()
        \\let formatted = 1.25.format_number("f", precision: 1)?
        \\test.error_kind(1.0.format_number("bad"), "text-format-number")
        \\assert fields == ["a", "b", "c"]
        \\assert wrapped == ["one", "two", "thre", "e"]
        \\assert changed == "x b"
        \\assert formatted == "1.2"
        \\
    , .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "deferred failures propagate with linear allocation traffic and a complete call path" {
    const source =
        \\error Deep = Bottom(message: Str)
        \\proc descend(n: Int) -> Result[Unit, Deep] {
        \\  if n == 0 { return Err(Deep.Bottom(message: "bottom")) }
        \\  defer { descend(n - 1)? }
        \\  Ok()
        \\}
        \\let depth = env.int("DEPTH", 3)?
        \\descend(depth)?
        \\
    ;
    var heap: [2]zxsh.eval.Stats = undefined;
    var arena_bytes: [2]usize = undefined;
    for ([_]usize{ 128, 1024 }, &heap, &arena_bytes) |depth, *stats, *bytes| {
        var state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer state.deinit();
        const arena = state.allocator();
        const size = try std.fmt.allocPrint(arena, "{d}", .{depth});
        var counted = testing.FailingAllocator.init(arena, .{});
        const ran = try runCounted(counted.allocator(), source, &.{.{ "DEPTH", size }});
        stats.* = ran.stats;
        bytes.* = counted.allocated_bytes;
        try testing.expectEqual(@as(u8, 3), ran.status);
        try testing.expectEqualStrings("", ran.stdout);
        var expected: std.Io.Writer.Allocating = .init(arena);
        try expected.writer.writeAll("err: Deep.Bottom: bottom\nexecutable: zxsh\nat t.xsh:4:11-4:26\ncall path:\n  1. proc descend at t.xsh:8:1-8:15\n");
        for (2..depth + 1) |i| try expected.writer.print("  {d}. proc descend at t.xsh:4:11-4:25\n", .{i});
        try testing.expectEqualStrings(expected.written(), ran.stderr);
        try testing.expectEqual(@as(u64, 0), stats.live_bytes);
        try testing.expectEqual(stats.allocations, stats.frees);
    }
    try testing.expect(heap[1].allocations < heap[0].allocations * 12);
    try testing.expect(heap[1].allocated_bytes < heap[0].allocated_bytes * 12);
    try testing.expect(heap[1].peak_live_bytes < heap[0].peak_live_bytes * 12);
    try testing.expect(arena_bytes[1] < arena_bytes[0] * 12);

    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "t.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 3 });
}

test "suspended stream cleanups restore context labels" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\stream rows() [error] -> Stream[Int] {
        \\  ctx "phase" {
        \\    yield 1
        \\    let parsed = "bad".parse_int()?
        \\    yield parsed
        \\  }
        \\}
        \\rows() |> each { |n| let _ = n }
        \\
    ;
    const ran = try runCounted(state.allocator(), source, &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, ran.stderr, "invalid integer `bad` (ctx: phase)"));
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "allocation failures release contextualized retry errors" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\error Problem = Bad
        \\pure attempt() -> Result[Int, Problem] { Err(Problem.Bad("broken")) }
        \\let original = attempt()
        \\let retried: Result[Int, Problem] = retry [] { ctx "phase" { original? } }
        \\if let Err(value) = retried { assert value.message == "broken (ctx: phase)" }
        \\if let Err(value) = original { assert value.message == "broken" }
    ;
    const prepared_result = try zxsh.prepare(state.allocator(), "retry.xsh", source, .run);
    try testing.expect(prepared_result == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ prepared_result, 0 });
}

test "allocation failures release stored retry call paths" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\proc inner() [error] -> Result[Int] { fail "broken" }
        \\proc outer() [error] -> Result[Int] { inner()? }
        \\let result = retry [] { ctx "phase" { outer()? } }
        \\result?
    ;
    const prepared_result = try zxsh.prepare(state.allocator(), "retry.xsh", source, .run);
    try testing.expect(prepared_result == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ prepared_result, 3 });
}

test "allocation failures release suspended stream frames" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\stream rows() [] -> Stream[Str] {
        \\  let first = "first"
        \\  yield first
        \\  yield "second"
        \\}
        \\proc main() [io] {
        \\  for item in rows() { print $item; break }
        \\  for item in rows() { print $item }
        \\}
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "unsupported stream signature positions are refused before execution" {
    for ([_][]const u8{
        "pure consume(values: Stream[Int]) -> Int { 0 }\nprint \"not reached\"\n",
        "proc consume(values: Stream[Unit]) {}\nprint \"not reached\"\n",
        "type Rows = List[Stream[Int]]\nproc consume(values: Rows) {}\nprint \"not reached\"\n",
    }) |source| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        switch (try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                var unsupported = false;
                for (result.diagnostics) |diagnostic| if (std.mem.eql(u8, diagnostic.code, "zxsh.unsupported")) { unsupported = true; };
                try testing.expect(unsupported);
            },
        }
    }
}

test "allocation failures release suspended stream cleanup state" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\stream rows() [io] -> Stream[Int] {
        \\  defer { print "closed" }
        \\  yield 1
        \\  yield 2
        \\}
        \\proc main() [io] {
        \\  for item in rows() { print $item; break }
        \\  for item in rows() { print $item }
        \\}
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "allocation failures release nested suspended producers" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\proc close(message: Str) [io] { print $message }
        \\stream child() [io, error] -> Stream[Int] {
        \\  defer close("child")
        \\  for n in range(3) { yield n }
        \\}
        \\stream parent() [io, error] -> Stream[Int] {
        \\  defer close("parent")
        \\  yield @child()
        \\}
        \\proc main() [io, error] {
        \\  let source = parent()
        \\  for n in source { print $n; break }
        \\}
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "allocation failures release iteration cleanup in a suspended producer" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\stream rows() [] -> Stream[Int] {
        \\  defer { print "outer" }
        \\  for item in [1, 2] {
        \\    defer { print f"inner:{item}" }
        \\    yield item
        \\  }
        \\}
        \\for item in rows() { print $item; break }
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "immutable stream aliases share cursor ownership under allocation failure" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\stream rows() -> Stream[Int] { yield 1; yield 2 }
        \\let original = rows()
        \\let alias = original
        \\for item in alias { assert item == 1; break }
        \\for item in original { assert false }
    ;
    const program = try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "par-map reports the earliest independently failing list index" {
    var memory: std.heap.ArenaAllocator = .init(testing.allocator);
    defer memory.deinit();
    const arena = memory.allocator();
    for ([_][]const u8{
        "let indices = [1, 2, 3]\n",
        "let indices = [3, 2, 1]\n",
    }) |prefix| {
        const source = try std.mem.concat(arena, u8, &.{ prefix,
            \\let values = ["only"]
            \\let _ = indices |> par-map(jobs: 8) { |i| values[i] }
            \\
        });
        const ran = try runCounted(arena, source, &.{});
        try testing.expectEqual(@as(u8, 3), ran.status);
        try testing.expect(std.mem.indexOf(u8, ran.stderr, "stream stage `par-map` item 0 failed: list index") != null);
        try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    }
}

test "par-map joins workers and frees transferred results" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\proc build(n: Int) [error] -> Result[List[Str]] { [f"value {n}"] }
        \\let values = [3, 2, 1] |> par-map(jobs: 2) { |item| build(item) }
        \\assert values == [Ok(["value 3"]), Ok(["value 2"]), Ok(["value 1"])]
        \\
    ;
    const arena = arena_state.allocator();
    const p = try zxsh.prepare(arena, "workers.xsh", source, .run);
    try testing.expect(p == .program);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var stats: zxsh.eval.Stats = .{};
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = .failing,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = p.program.source,
        .stats = &stats,
    }, p.program.ir);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqual(@as(u64, 0), stats.live_bytes);
    try testing.expectEqual(stats.allocations, stats.frees);
}

test "percent decoding consumes only hex pairs and reports decoded UTF-8 offsets" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try zxsh.prepare(arena, "decode.xsh",
        \\pure decode(value: Str) -> Result[Str, Error] { value.percent_decode() }
        \\assert decode("a+b")? == "a+b"
        \\assert "x+%2b%2F%00".percent_decode(plus_as_space: true)? == "x +/\0"
        \\assert "x+%2b".percent_decode(false)? == "x++"
        \\assert "%25%32%46".percent_decode()? == "%2F"
        \\assert "%+a%-0%_0%2%q%%41%é%".percent_decode()? == "%+a%-0%_0%2%q%A%é%"
        \\assert "%c3%A9".percent_decode()? == "é"
        \\test.error_kind("%c3".percent_decode(), "invalid-utf8")?
        \\match "é%41%FF".percent_decode() {
        \\  Ok(_) => assert false
        \\  Err(e) => assert e.message == "percent-decoded data is not valid UTF-8 at byte 3"
        \\}
    , .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, @as(u8, 0) });
    try expectDiagnostic(arena, "let bad = \"x\".percent_decode(plus_as_space: 1)\n", "check.type-mismatch");
    try expectDiagnostic(arena, "let bad = \"x\".percent_decode(wrong: true)\n", "check.named-arg");
    try expectDiagnostic(arena, "let bad = \"x\".percent_decode(true, false)\n", "check.arity");
    try expectDiagnostic(arena, "let bad = \"x\".percent_decode(true, plus_as_space: false)\n", "check.arity");
    try expectDiagnostic(arena, "let n = 1\nlet bad = n.percent_decode()\n", "check.unknown-method");
    try expectDiagnostic(arena, "let n = 1\nlet bad = n.percent_decode(plus_as_space: true)\n", "check.unknown-method");
}

test "workers evaluate supported pure host calls" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let decoded = ["aGk=", "aGk="] |> par-map(jobs: 2) { |text| text.base64_decode()?.utf8()? }
        \\assert decoded == ["hi", "hi"]
        \\let urls = ["%41", "+%2B"] |> par-map(jobs: 2) { |text| text.percent_decode(true)? }
        \\assert urls == ["A", " +"]
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "workers evaluate pure module and method host calls" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let decoded = ["a=1", "a=1"] |> par-map(jobs: 2) { |text| json.encode(toml.decode(text)?)? }
        \\assert decoded == ["{\"a\":1}", "{\"a\":1}"]
        \\let quoted = [1, 1] |> par-map(jobs: 2) { |n| shlex.quote("a b") }
        \\assert quoted == ["'a b'", "'a b'"]
        \\let majors = [1] |> par-map(jobs: 2) { |n| fs.dev_major(fs.makedev(8, n)) }
        \\assert majors == [8]
        \\let paths = [1, 1] |> par-map(jobs: 2) { |n| p"a.txt".with_ext("md").display() }
        \\assert paths == ["a.md", "a.md"]
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "allocation failures release worker frames and partial worker results" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\proc build(n: Int) [error] -> Result[List[Str]] { [f"value {n}"] }
        \\let values = [1] |> par-map(jobs: 2) { |item| build(item) }
        \\assert values == [Ok(["value 1"])]
        \\
    ;
    const p = try zxsh.prepare(arena, "workers.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "allocation failure releases an owned par-map fault" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\proc check(n: Int) [error] -> Int {
        \\  let details = f"input {n} was zero"
        \\  assert n != 0, details
        \\  n
        \\}
        \\let values = [0] |> par-map(jobs: 2) { |item| check(item) }
        \\print values[0]
        \\
    ;
    const p = try zxsh.prepare(state.allocator(), "worker-fault.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 3 });
}

test "a worker propagates a typed Result to its enclosing function" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc parse(x: Int) [error] -> Result[Int, Str] {
        \\  if x == 0 { return Err("bad") }
        \\  Ok(x)
        \\}
        \\proc apply(xs: List[Int]) [error] -> Result[List[Int], Str] {
        \\  Ok(xs |> par-map(jobs: 2) { |x| parse(x)? })
        \\}
        \\assert apply([1, 0]) == Err("bad")
        \\assert apply([1, 2])? == [1, 2]
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "a worker refuses text Result propagation into a try block" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\pure parse(x: Int) -> Result[Int, Str] {
        \\  if x == 0 { return Err("bad") }
        \\  Ok(x)
        \\}
        \\let outcome = try { [1, 0] |> par-map(jobs: 2) { |x| parse(x)? } }
        \\
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "workers.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expectEqualStrings("Result propagation out of a multi-worker par-map callback is not supported by zxsh yet", r.diagnostics[0].message);
        },
    }
}

test "the verifier rejects escaping Result unwrapping in a worker" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\proc parse(x: Int) [error] -> Result[Int, Str] {
        \\  if x == 0 { return Err("bad") }
        \\  Ok(x)
        \\}
        \\proc total() -> Int {
        \\  let results = [1, 0] |> par-map(jobs: 2) { |x|
        \\    { if let Ok(value) = parse(x) { value } else { 0 } }
        \\  }
        \\  results.len()
        \\}
        \\assert total() == 2
        \\
    ;
    const p = try prepared(arena, source);
    var mutable = try Mutable.init(arena, p);
    const parent: u32 = for (mutable.functions, 0..) |function, i| {
        if (std.mem.eql(u8, function.name, "total")) break @intCast(i);
    } else return error.TestUnexpectedResult;
    const worker = mutable.code[mutable.find(parent, .par_map)].d;
    mutable.code[mutable.find(worker, .result_value)].op = .result_unwrap;
    try expectRejected(arena, mutable.program(), "typed error cannot propagate to the return type");
}

test "allocation failures release propagated worker results" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\error Oops = Bad : InvalidData
        \\proc check(n: Int) [error] -> Result[Int] { if n == 0 { Err(Oops.Bad("zero")) } else { Ok(n) } }
        \\proc apply() [error] -> Result[List[Int]] { [0] |> par-map(jobs: 2) { |n| check(n)? } }
        \\let result = apply()
        \\assert result is Err(_)
        \\
    ;
    const p = try zxsh.prepare(state.allocator(), "worker-propagation.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "entry propagates worker failures without a Result return" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\error WorkerError = failed(message: Str)
        \\pure outcome() -> Result[Int] { Err(WorkerError.failed(message: "worker failed")) }
        \\let values = [1, 2] |> par-map(jobs: 2) { |number| outcome()? } |> collect
        \\print "unreachable"
        \\
    ;
    const ran = try runCounted(state.allocator(), source, &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "WorkerError.failed: worker failed") != null);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try testing.expectEqual(ran.stats.allocations, ran.stats.frees);
    const sweep_source = try std.mem.replaceOwned(u8, state.allocator(), source, "[1, 2]", "[1]");
    const program = try zxsh.prepare(state.allocator(), "worker-propagation.xsh", sweep_source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 3 });
}

test "the verifier rejects worker returns with a mismatched enclosing type" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\proc choose(xs: List[Int]) -> Str {
        \\  let values = xs |> par-map(jobs: 2) { |x|
        \\    return "found" when x == 1
        \\    x
        \\  }
        \\  "missing"
        \\}
        \\assert choose([1, 2]) == "found"
        \\
    ;
    const p = try prepared(arena, source);
    var mutable = try Mutable.init(arena, p);
    const parent: u32 = for (mutable.functions, 0..) |function, i| {
        if (std.mem.eql(u8, function.name, "choose")) break @intCast(i);
    } else return error.TestUnexpectedResult;
    const worker = mutable.code[mutable.find(parent, .par_map)].d;
    const ret = mutable.find(worker, .ret);
    mutable.code[ret].a = mutable.program().extra[mutable.program().functions[worker].worker_slots.?.start];
    try expectRejected(arena, mutable.program(), "return value does not match the return type");
}

test "workers print, open databases and hand back closed handles" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc emit(n: Int) [io] -> Int { print $n; n }
        \\proc foreign() [fs, error] -> Result[SqliteDb] {
        \\  let handles = [1, 2] |> par-map(jobs: 2) { |_| sqlite.memory()? }
        \\  handles[0]
        \\}
        \\let values = [1, 1] |> par-map(jobs: 2) { |item| emit(item) }
        \\assert values == [1, 1]
        \\let db = foreign()?
        \\assert db.query("SELECT 1") is Err(.Closed {..})
        \\let single = [1] |> par-map(jobs: 2) { |_| sqlite.memory()? }
        \\let kept = single[0]
        \\assert kept.query("SELECT 1")?.rows[0][0] == 1
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("1\n1\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "workers verify record callbacks and guard hidden writes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const run =
        \\type Observe = proc(name: Str) -> Result[Str, Error]
        \\type Task = {probe: Observe}
        \\proc inspect(tasks: Map[Task], jobs: Int) -> Result[List[Str], Error] {
        \\  ["slow", "fast"] |> par-map(jobs: jobs) { |name|
        \\    let task = tasks.get(name)?
        \\    task.probe(name)?
        \\  } |> collect()
        \\}
        \\let task = Task(probe: probe)
        \\let tasks: Map[Task] = {slow: task, fast: task}
        \\print (inspect(tasks, 2)?.join(","))
        \\
    ;
    const ok = try runCounted(arena, "proc probe(name: Str) -> Result[Str, Error] { Ok(name) }\n" ++ run, &.{});
    try testing.expectEqual(@as(u8, 0), ok.status);
    try testing.expectEqualStrings("slow,fast\n", ok.stdout);
    try testing.expectEqualStrings("", ok.stderr);
    const write = try runCounted(arena, "var shared = 0\nproc probe(name: Str) -> Result[Str, Error] { shared = 1; Ok(name) }\n" ++ run, &.{});
    try testing.expectEqual(@as(u8, 3), write.status);
    try testing.expect(std.mem.indexOf(u8, write.stderr, "cannot assign to captured binding `shared`") != null);
    const refused = try runCounted(arena, "proc read() { let _ = io.stdin_bytes()? }\nproc probe(name: Str) -> Result[Str, Error] { print $name; read(); Ok(name) }\n" ++ run, &.{});
    try testing.expectEqual(@as(u8, 2), refused.status);
    try testing.expectEqualStrings("", refused.stdout);
    try testing.expect(std.mem.indexOf(u8, refused.stderr, "err[zxsh.unsupported]: external effects or nested workers") != null);
}

test "a worker refuses external effects reached through a proc" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\proc slurp(n: Int) [io, error] -> Int { let _ = io.stdin_bytes()?; n }
        \\let values = [1, 2] |> par-map(jobs: 2) { |item| slurp(item) }
        \\
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "workers.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expectEqualStrings("external effects or nested workers in a multi-worker par-map callback are not supported by zxsh yet", r.diagnostics[0].message);
        },
    }
}

test "allocation failures release delegated list and collected stream values" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\stream rows() [] -> Stream[List[Int]] {
        \\  yield [1, 2]
        \\  yield @[[3], [4, 5]]
        \\}
        \\proc main() [io] {
        \\  for item in rows() { print ${item.len()}; break }
        \\  let all = rows() |> collect()
        \\  print ${all.len()}
        \\}
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "a missing working directory preserves both command cleanup and primary diagnostics" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try zxsh.prepare(arena, "test.xsh",
        \\proc cleanup() [process, error] { run zxsh-missing-cleanup-command }
        \\defer { cleanup() }
        \\let zero = 0
        \\let _ = 1 / zero
        \\
    , .run);
    try testing.expect(p == .program);
    var vtable = testing.io.vtable.*;
    vtable.processCurrentPath = struct {
        fn unlinked(_: ?*anyopaque, _: []u8) std.process.CurrentPathError!usize {
            return error.CurrentDirUnlinked;
        }
    }.unlinked;
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = .{ .userdata = testing.io.userdata, .vtable = &vtable },
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = p.program.source,
    }, p.program.ir);
    try testing.expectEqual(@as(u8, 3), status);
    try testing.expect(std.mem.indexOf(u8, err.written(), "cwd: .\nargv: zxsh-missing-cleanup-command") != null);
    try testing.expect(std.mem.indexOf(u8, err.written(), "err: division-by-zero: division by zero") != null);
}

fn runTypedErrorUnderAllocator(gpa: std.mem.Allocator, p: zxsh.Prepared) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    var err: std.Io.Writer.Allocating = .init(testing.allocator);
    defer err.deinit();
    const status = try zxsh.eval.run(arena, .{
        .gpa = gpa,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &env,
        .source = p.program.source,
    }, p.program.ir);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("bad=7\n", out.written());
}

fn runRecoveryUnderAllocator(gpa: std.mem.Allocator, p: zxsh.Prepared) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    var err: std.Io.Writer.Allocating = .init(testing.allocator);
    defer err.deinit();
    const status = try zxsh.eval.run(arena, .{
        .gpa = gpa,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &env,
        .source = p.program.source,
    }, p.program.ir);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("7\n", out.written());
}

test "caught assertions release their payloads under allocation failure" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\proc value() -> Result[Int] {
        \\  let result: Result[Int] = try { assert false, f"bad {2}"; 1 }
        \\  return result
        \\}
        \\print ${value() ?? 7}
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runRecoveryUnderAllocator, .{p});
}

fn runRecoveryFailureUnderAllocator(gpa: std.mem.Allocator, p: zxsh.Prepared) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    var err: std.Io.Writer.Allocating = .init(testing.allocator);
    defer err.deinit();
    const status = try zxsh.eval.run(arena, .{
        .gpa = gpa,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &env,
        .source = p.program.source,
    }, p.program.ir);
    try testing.expectEqual(@as(u8, 3), status);
    try testing.expect(std.mem.indexOf(u8, err.written(), "AssertionError.Failed: assertion failed: false: caught 2") != null);
}

test "try catches eager pipeline capacity failures with host errno and cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\let lowest = 0 - 9223372036854775807 - 1
        \\let failed = try {
        \\  defer { print "cleanup" }
        \\  ["a", "b", "c"] |> repeat(9223372036854775807)
        \\}
        \\assert failed is Err(is HostIo)
        \\if let Err(error) = failed { assert error.errno == 12 }
        \\let second = try { [] |> range(lowest, 9223372036854775807) }
        \\assert second is Err(is HostIo)
        \\if let Err(error) = second { assert error.errno == 12 }
        \\let ok = try { [] |> range(4, 1) }
        \\assert ok? == [4, 3, 2]
        \\let small = try { [1, 2] |> repeat(2) }
        \\assert small? == [1, 2, 1, 2]
        \\let zero = try { [1, 2] |> repeat(-2) }
        \\assert zero? == []
        \\print "done"
        \\
    ;
    const ran = try runCounted(arena, source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("cleanup\ndone\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    const program = try zxsh.prepare(arena, "capacity.xsh", source, .run);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "eager pipelines in try keep argument and recovery checks" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectFirstCode(arena, "let x = try { [1] |> repeat(\"x\") }\n", "check.type-mismatch");
    try expectFirstCode(arena, "let x = try { [1] |> repeat(1, 2) }\n", "zxsh.unsupported");
    try expectFirstCode(arena, "let x = try { [] |> range(1) }\n", "zxsh.unsupported");
    try expectFirstCode(arena, "proc count() -> Int { 2 }\nlet x = try { [1] |> repeat(count()) }\n", "zxsh.unsupported");
    try expectFirstCode(arena, "error Stop = Bad(message: Str)\nlet x: Result[List[Int], Stop] = try { [1] |> repeat(2) }\n", "zxsh.unsupported");
}

test "propagated recovered assertions and deferred cleanup survive allocation failure" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\proc value() [error] -> Result[Unit] {
        \\  defer { let _ = f"cleanup {2}" }
        \\  let result: Result[Unit] = try { assert false, f"caught {2}" }
        \\  result?
        \\}
        \\value()?
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runRecoveryFailureUnderAllocator, .{p});
}

fn runDynamicModuleUnderAllocator(gpa: std.mem.Allocator, p: zxsh.Prepared, path: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    var err: std.Io.Writer.Allocating = .init(testing.allocator);
    defer err.deinit();
    const status = try zxsh.eval.run(arena, .{
        .gpa = gpa,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{path},
        .env = &env,
        .source = p.program.source,
        .compile_module = zxsh.prepareModule,
    }, p.program.ir);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings(expected, out.written());
}

test "loaded modules see the entry's arguments and element type" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const file = try std.fs.path.join(arena, &.{ path, "reader.xsh" });
    const reader =
        \\##! Reader.
        \\## Reads the first script argument.
        \\export proc first() -> Str {
    ;
    const contract = "type Reader = module { export proc first() -> Str }\n";
    const text = try zxsh.prepare(arena, "text.xsh", contract ++
        \\let r = module.load(Path(args[0]))?.require(Reader)?
        \\print (r.first())
    , .run);
    const raw = try zxsh.prepare(arena, "bytes.xsh", contract ++
        \\proc main(...argv: List[Bytes]) {
        \\  let r = module.load(Path(argv[0].utf8()?))?.require(Reader)?
        \\  print (r.first())
        \\}
    , .run);
    try testing.expect(text == .program and raw == .program);
    const expected = try std.mem.concat(arena, u8, &.{ file, "\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "reader.xsh", .data = reader ++ " args[0] }\n" });
    try runDynamicModuleUnderAllocator(testing.allocator, text, file, expected);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "reader.xsh", .data = reader ++ " args[0].utf8() ?? \"invalid\" }\n" });
    try runDynamicModuleUnderAllocator(testing.allocator, raw, file, expected);
}

test "loaded pure initializers see initialized imports in dependency order" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "base.xsh", .data =
        \\##! Base.
        \\## Reads a number.
        \\export pure number() -> Int { 41 }
    });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib.xsh", .data =
        \\##! Library.
        \\use base
        \\let value: Int = base.number()
        \\## Computes the answer.
        \\export pure answer() -> Int { value + 1 }
    });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "plugin.xsh", .data =
        \\##! Plugin.
        \\use lib as answers
        \\## Computed answer.
        \\export let value: Int = answers.answer()
    });
    const path = try tmp.dir.realPathFileAlloc(testing.io, "plugin.xsh", arena);
    const p = try zxsh.prepare(arena, "test.xsh",
        \\type Plugin = module { export let value: Int }
        \\let plugin = module.load(Path(args[0]))?.require(Plugin)?
        \\print ${plugin.value}
    , .run);
    try testing.expect(p == .program);
    try runDynamicModuleUnderAllocator(testing.allocator, p, path, "42\n");
}

test "module identity keeps initialized handles across reentry and reloads changed leaves" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const text = try std.fmt.allocPrint(arena,
        \\##! A module holding a checked handle.
        \\type Leaf = module {{ export let version: Int }}
        \\type Peer = module {{ export pure get() -> Int }}
        \\let leaf = module.load(p"{s}/leaf.xsh")?.require(Leaf)?
        \\## Reads the retained version.
        \\export pure get() -> Int {{ leaf.version }}
        \\## Loads this program again after initialization.
        \\export proc again() [fs, error] -> Result[Int, Error] {{
        \\  let peer = module.load(p"{s}/outer.xsh")?.require(Peer)?
        \\  peer.get()
        \\}}
    , .{ root, root });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "outer.xsh", .data = text });
    const p = try zxsh.prepare(arena, "test.xsh",
        \\type Outer = module { export pure get() -> Int, export proc again() [fs, error] -> Result[Int, Error] }
        \\type Leaf = module { export let version: Int }
        \\let root = Path(args[0])
        \\let leaf = fp"{root}/leaf.xsh"
        \\leaf.write("##! Leaf.\n## Version.\nexport let version = 1\n")?
        \\let child = module.load(fp"{root}/outer.xsh")?.require(Outer)?
        \\print child.get()
        \\leaf.write("##! Leaf.\n## Version.\nexport let version = 2\n")?
        \\print child.again()?
        \\print module.load(leaf)?.require(Leaf)?.version
        \\print child.get()
    , .run);
    try testing.expect(p == .program);
    try runDynamicModuleUnderAllocator(testing.allocator, p, root, "1\n1\n2\n1\n");
}

test "nested module initialization unwinds a cycle and releases a retained chain" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    for (0..32) |i| {
        const name = try std.fmt.allocPrint(arena, "{d}.xsh", .{i});
        const data = try std.fmt.allocPrint(arena, "##! Link.\nlet child = module.load(p\"{s}/{d}.xsh\")?\n", .{ root, (i + 1) % 32 });
        try tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = data });
    }
    const test_file = try std.fs.path.join(arena, &.{ root, "0.xsh" });
    const p = try zxsh.prepare(arena, "test.xsh",
        \\match module.load(Path(args[0])) {
        \\  Ok(_) => print "ok"
        \\  Err(failure) => print $failure.message
        \\}
    , .run);
    try testing.expect(p == .program);
    try runDynamicModuleUnderAllocator(testing.allocator, p, test_file, "cyclic module import\n");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "31.xsh", .data = "##! Leaf.\n" });
    try runDynamicModuleUnderAllocator(testing.allocator, p, test_file, "ok\n");
}

test "a caller deadline interrupts delegated module execution and resumes the caller" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "sleeper.xsh", .data =
        \\##! Deadline fixture.
        \\## Sleeps before returning.
        \\export proc pause() [time, error] -> Result[Int, Error] { time.sleep(300ms); 1 }
    });
    const path = try tmp.dir.realPathFileAlloc(testing.io, "sleeper.xsh", arena);
    const p = try zxsh.prepare(arena, "test.xsh",
        \\type Api = module { export proc pause() [time, error] -> Result[Int, Error] }
        \\let child = module.load(Path(args[0]))?.require(Api)?
        \\let outcome = within 20ms { child.pause() }
        \\print (outcome is Err(_))
        \\print "alive"
    , .run);
    try testing.expect(p == .program);
    try runDynamicModuleUnderAllocator(testing.allocator, p, path, "true\nalive\n");
}

test "delegated module calls own their globals and release nested frames on allocation failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const file = try std.fs.path.join(arena, &.{ path, "nested.xsh" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "nested.xsh", .data =
        \\##! Recursively loads this program after initialization.
        \\let prefix = "nested"
        \\type Api = module { export proc run_it(path: Path, n: Int) [fs, error] -> Result[Int, Error] }
        \\## Counts calls.
        \\export proc run_it(path: Path, n: Int) [fs, error] -> Result[Int, Error] {
        \\  if n == 0 { return Ok(prefix.byte_len()) }
        \\  let peer = module.load(path)?.require(Api)?
        \\  peer.run_it(path, n - 1)? + 1
        \\}
    });
    const script =
        \\type Api = module { export proc run_it(path: Path, n: Int) [fs, error] -> Result[Int, Error] }
        \\let child = module.load(Path(args[0]))?.require(Api)?
        \\print child.run_it(Path(args[0]),
    ;
    const shallow = try zxsh.prepare(arena, "shallow.xsh", script ++ "1)?\n", .run);
    try testing.expect(shallow == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runDynamicModuleUnderAllocator, .{ shallow, file, "7\n" });
    const deep = try zxsh.prepare(arena, "deep.xsh", script ++ "100)?\n", .run);
    try testing.expect(deep == .program);
    try runDynamicModuleUnderAllocator(testing.allocator, deep, file, "106\n");
}

test "dynamic child and its returned values survive allocation failures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data =
        \\##! A module.
        \\let prefix = "child:"
        \\pure fallback() -> Str { prefix }
        \\## A label.
        \\export pure label(value: Str = fallback()) -> Str { value }
        \\
    });
    const path = try tmp.dir.realPathFileAlloc(testing.io, "child.xsh", arena);
    const p = try zxsh.prepare(arena, "test.xsh",
        \\type Labeler = module { export pure label(value: Str = "contract") -> Str }
        \\let child = module.load(Path(args[0]))?.require(Labeler)?
        \\print ${child.label()}${child.label("child:x")}
        \\
    , .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runDynamicModuleUnderAllocator, .{ p, path, "child:child:x\n" });

    const stream = try zxsh.prepare(arena, "stream.xsh",
        \\type Labeler = module { export pure label(value: Str = "contract") -> Str }
        \\stream rows() [] -> Stream[Int] { yield 1; yield 2 }
        \\let child = module.load(Path(args[0]))?.require(Labeler)?
        \\for item in rows() { print ${child.label(f"{item}")} }
        \\
    , .run);
    try testing.expect(stream == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runDynamicModuleUnderAllocator, .{ stream, path, "1\n2\n" });
}

test "dynamic pure functions take structural data and return a broad text result" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data =
        \\##! A module.
        \\## Renders its input.
        \\export pure render(data: Any) -> Result[Str, Error] { template.render("{{.value}}", data) }
        \\## Returns a literal.
        \\export pure literal() -> Result[Str, Error] { Ok("literal") }
        \\## Returns a rendering error.
        \\export pure broken() -> Result[Str, Error] { template.render("{{", null) }
        \\
    });
    const path = try tmp.dir.realPathFileAlloc(testing.io, "child.xsh", arena);
    const p = try zxsh.prepare(arena, "test.xsh",
        \\type Plugin = module {
        \\  export pure render(data: Any) -> Result[Str, Error]
        \\  export pure literal() -> Result[Str, Error]
        \\  export pure broken() -> Result[Str, Error]
        \\}
        \\let child = module.load(Path(args[0]))?.require(Plugin)?
        \\print (child.render({value: "external"})?)
        \\print (child.literal()?)
        \\test.error_kind(child.broken(), "template-syntax")?
        \\
    , .run);
    try testing.expect(p == .program);
    try runDynamicModuleUnderAllocator(testing.allocator, p, path, "external\nliteral\n");
}

fn runDynamicVersions(p: zxsh.Prepared, path: []const u8, limit: []const u8) !zxsh.eval.Stats {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    try env.put("DYNAMIC_LIMIT", limit);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var stats: zxsh.eval.Stats = .{};
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{path},
        .env = &env,
        .source = p.program.source,
        .compile_module = zxsh.prepareModule,
        .stats = &stats,
    }, p.program.ir);
    if (status != 0) std.debug.print("dynamic versions failed: {s}\n", .{err.written()});
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqual(@as(u64, 0), stats.live_bytes);
    return stats;
}

test "replaced module versions are released when their handles are dropped" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = "" });
    const path = try tmp.dir.realPathFileAlloc(testing.io, "child.xsh", arena);
    const p = try zxsh.prepare(arena, "test.xsh",
        \\type Labeler = module { export pure label(value: Str) -> Str }
        \\let file_path = Path(args[0])
        \\let limit = env.int("DYNAMIC_LIMIT", 4)?
        \\var index = 0
        \\while index < limit {
        \\  file_path.write("##! A module.\n## A label.\nexport pure label(value: Str) -> Str { \"" + f"{index}" + "\" }\n")
        \\  let child = module.load(file_path)?.require(Labeler)?
        \\  assert child.label("ignored") == f"{index}"
        \\  index += 1
        \\}
        \\
    , .run);
    try testing.expect(p == .program);
    const small = try runDynamicVersions(p, path, "4");
    const large = try runDynamicVersions(p, path, "40");
    try testing.expect(large.peak_live_bytes <= small.peak_live_bytes * 3);
}

test "caught typed error payloads are released between try iterations" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\error LoopFailure = Failed(item: Int)
        \\pure fail(item: Int) -> Result[Int, LoopFailure] { Err(LoopFailure.Failed(item)) }
        \\var index = 0
        \\while index < 4 {
        \\  let result: Result[Int, LoopFailure] = try { fail(index)? }
        \\  index += 1
        \\}
        \\
    ;
    const small = try runCounted(arena, source, &.{});
    const large_source = try std.mem.replaceOwned(u8, testing.allocator, source, "index < 4", "index < 40");
    defer testing.allocator.free(large_source);
    const large = try runCounted(arena, large_source, &.{});
    try testing.expectEqual(@as(u8, 0), small.status);
    try testing.expectEqual(@as(u8, 0), large.status);
    try testing.expectEqual(@as(u64, 0), small.stats.live_bytes);
    try testing.expectEqual(@as(u64, 0), large.stats.live_bytes);
    try testing.expect(large.stats.peak_live_bytes <= small.stats.peak_live_bytes * 3);
}

test "a maltyped child returns a load error and unsupported initialization is refused" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "unsafe.xsh", .data =
        \\##! Effectful dependency.
        \\## Prints a marker.
        \\export proc init() [io] -> Str { print "poison"; "x" }
    });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = "##! A module.\n## Label.\nexport pure label(value: Str) -> Str { missing(value) }\n" });
    const path = try tmp.dir.realPathFileAlloc(testing.io, "child.xsh", arena);
    const p = try zxsh.prepare(arena, "test.xsh",
        \\type Labeler = module { export pure label(value: Str) -> Str }
        \\let child = module.load(Path(args[0]))?.require(Labeler)?
        \\print ${child.label("x")}
        \\
    , .run);
    try testing.expect(p == .program);
    var env: std.process.Environ.Map = .init(arena);
    const cases = [_]struct { source: []const u8, status: u8, error_prefix: []const u8 }{
        .{
            .source = "##! A module.\n## Label.\nexport pure label(value: Str) -> Str { missing(value) }\n",
            .status = 3,
            .error_prefix = "err: module-load: ",
        },
        .{
            .source = "##! A module.\nproc init() [io] -> Str { print \"side\"; \"x\" }\nlet value = init()\n## Label.\nexport pure label(value: Str) -> Str { value }\n",
            .status = 2,
            .error_prefix = "err[zxsh.unsupported]",
        },
        .{
            .source = "##! A module.\nuse unsafe\nlet value = unsafe.init()\n## Label.\nexport pure label(value: Str) -> Str { value }\n",
            .status = 2,
            .error_prefix = "err[zxsh.unsupported]",
        },
    };
    for (cases) |input| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = input.source });
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        const status = try zxsh.eval.run(arena, .{
            .gpa = testing.allocator,
            .io = testing.io,
            .out = &out.writer,
            .err = &err.writer,
            .executable = "zxsh",
            .args = &.{path},
            .env = &env,
            .source = p.program.source,
            .compile_module = zxsh.prepareModule,
        }, p.program.ir);
        try testing.expectEqual(input.status, status);
        try testing.expectEqualStrings("", out.written());
        try testing.expect(std.mem.indexOf(u8, err.written(), input.error_prefix) != null);
    }
}

test "result tail completion keeps ordinary branch and empty body limits" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const cases = [_]struct { source: []const u8, code: []const u8 }{
        .{ .source = "proc f() -> Any {}\n", .code = "check.missing-return" },
        .{ .source = "proc f() -> Result[Any] {}\n", .code = "check.missing-return" },
        .{ .source = "proc f() [error] -> Result[Int] { 1 }\nlet x = if true { f() } else { 0 }\n", .code = "check.type-mismatch" },
        .{ .source = "proc path() {\n}\n", .code = "check.standard-module-shadow" },
        .{ .source = "proc f() -> Int { let xs = [1]; xs[0]? }\n", .code = "zxsh.unsupported" },
        .{ .source = "pure f(xs: List[Result[Int]]) -> Int { xs[0]? }\n", .code = "check.try-context" },
    };
    for (cases) |case| {
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| try testing.expectEqualStrings(case.code, result.diagnostics[0].code),
        }
    }
}

test "fieldless error constructors refuse unsupported argument shapes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const sources = [_][]const u8{
        "error E = A : InvalidData\nlet r: Result[Int] = Err(E.A(message: \"bad\"))\n",
        "error E = A : InvalidData\nlet r: Result[Int] = Err(E.A(\"one\", \"two\"))\n",
    };
    for (sources) |source| {
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code),
        }
    }
}

test "typed error payload ownership survives allocation failures" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\error Trouble = Bad(text: Str)
        \\proc value() [error] -> Result[Int, Trouble] { return Err(Trouble.Bad(f"{7}")) }
        \\proc forward() [error] -> Result[Int, Trouble] {
        \\  defer { let zero = 0; let _ = 1 / zero }
        \\  return value()?
        \\}
        \\match forward() {
        \\  Ok(item) => print $item
        \\  Err(Trouble.Bad {text}) => print f"bad={text}"
        \\}
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runTypedErrorUnderAllocator, .{p});
}

test "capturing a typed failure acquires its payload after fallible formatting" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\error Trouble = Bad(text: Str)
        \\pure value() -> Result[Int, Trouble] { Err(Trouble.Bad("7")) }
        \\let result: Result[Int, Trouble] = try { value()? }
        \\match result {
        \\  Err(Trouble.Bad {text}) => print f"bad={text}"
        \\  else => print "unexpected"
        \\}
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "capture.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runTypedErrorUnderAllocator, .{p});
}

test "discarded typed errors release their payloads during a loop" {
    var heap = test_heap.init();
    defer _ = heap.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\error Trouble = Bad(text: Str)
        \\proc value(n: Int) [error] -> Result[Int, Trouble] {
        \\  return Err(Trouble.Bad(f"payload with a sizeable prefix for each failure {n}"))
        \\}
        \\let count = env.int("TYPED_ERROR_COUNT", 20)?
        \\var index = 0
        \\while index < count {
        \\  match value(index) {
        \\    Ok(item) => let _ = item
        \\    Err(Trouble.Bad {text}) => let _ = text
        \\  }
        \\  index += 1
        \\}
        \\
    ;
    var peaks: [2]u64 = undefined;
    for ([_][]const u8{ "20", "2000" }, &peaks) |count, *peak| {
        const ran = try runCountedWithHeap(arena, source, &.{.{ "TYPED_ERROR_COUNT", count }}, heap.allocator());
        try testing.expectEqual(@as(u8, 0), ran.status);
        try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
        peak.* = ran.stats.peak_live_bytes;
    }
    try testing.expect(peaks[1] < peaks[0] * 2);
}

fn failureLoopStorage(p: zxsh.Prepared, path: []const u8, count: []const u8) !struct { arena: usize, heap: zxsh.eval.Stats } {
    var heap = test_heap.init();
    defer _ = heap.deinit();
    var runtime: std.heap.ArenaAllocator = .init(testing.allocator);
    defer runtime.deinit();
    const arena = runtime.allocator();
    const env: std.process.Environ.Map = .init(arena);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var stats: zxsh.eval.Stats = .{};
    const status = try zxsh.eval.run(arena, .{
        .gpa = heap.allocator(), .io = testing.io, .out = &out.writer, .err = &err.writer,
        .executable = "zxsh", .args = &.{ path, count }, .env = &env,
        .source = p.program.source, .compile_module = zxsh.prepareModule, .stats = &stats,
    }, p.program.ir);
    if (status != 0) std.debug.print("failure loop failed: {s}\n", .{err.written()});
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqual(@as(u64, 0), stats.live_bytes);
    return .{ .arena = runtime.queryCapacity(), .heap = stats };
}

test "discarded sqlite and module failures stay bounded during execution" {
    var preparation: std.heap.ArenaAllocator = .init(testing.allocator);
    defer preparation.deinit();
    const arena = preparation.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "bad.xsh", .data = "##! A module.\nexport pure broken() -> Int { missing }\n" });
    const bad = try tmp.dir.realPathFileAlloc(testing.io, "bad.xsh", arena);
    const dir = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const missing = try std.fs.path.join(arena, &.{ dir, "missing.xsh" });
    const prepared_program = try zxsh.prepare(arena, "test.xsh",
        \\let file_path = Path(args[0])
        \\let count = args[1].parse_int()?
        \\with db = sqlite.memory()? {
        \\  var index = 0
        \\  while index < count {
        \\    assert db.execute("invalid SQL") is Err(_)
        \\    assert module.load(file_path) is Err(_)
        \\    index += 1
        \\  }
        \\}
        \\
    , .run);
    try testing.expect(prepared_program == .program);
    for ([_][]const u8{ missing, bad }) |path| {
        const small = try failureLoopStorage(prepared_program, path, "100");
        const large = try failureLoopStorage(prepared_program, path, "10000");
        try testing.expect(large.arena <= small.arena + 4096);
        try testing.expect(large.heap.peak_live_bytes <= small.heap.peak_live_bytes * 2);
    }
}

test "root bundle failures release their payloads with and without NetError patterns" {
    var preparation: std.heap.ArenaAllocator = .init(testing.allocator);
    defer preparation.deinit();
    const arena = preparation.allocator();
    const typed = try zxsh.prepare(arena, "test.xsh",
        \\let count = args[1].parse_int()?
        \\var index = 0
        \\while index < count {
        \\  match net.validate_root_bundle(b"-----BEGIN CERTIFICATE-----\nAAAA\n") {
        \\    Err(NetError.TrustStore {message, status}) => assert message == "missing certificate PEM end marker" and status == null
        \\    else => assert false
        \\  }
        \\  index += 1
        \\}
        \\
    , .run);
    const untyped = try zxsh.prepare(arena, "test.xsh",
        \\let count = args[1].parse_int()?
        \\var index = 0
        \\while index < count {
        \\  match net.validate_root_bundle(b"") {
        \\    Ok(_) => assert false
        \\    Err(failure) => assert failure.message == "root bundle contains no certificates"
        \\  }
        \\  index += 1
        \\}
        \\
    , .run);
    for ([_]zxsh.Prepared{ typed, untyped }) |prepared_program| {
        try testing.expect(prepared_program == .program);
        const small = try failureLoopStorage(prepared_program, "unused", "100");
        const large = try failureLoopStorage(prepared_program, "unused", "10000");
        try testing.expect(large.arena <= small.arena + 4096);
        try testing.expect(large.heap.peak_live_bytes <= small.heap.peak_live_bytes * 2);
    }
}

fn typedErrorArenaCapacity(p: zxsh.Prepared, payload: []const u8, count: []const u8) !usize {
    var heap = test_heap.init();
    defer _ = heap.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = heap.allocator(),
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{ payload, count },
        .env = &env,
        .source = p.program.source,
    }, p.program.ir);
    try testing.expectEqual(@as(u8, 0), status);
    return arena_state.queryCapacity();
}

test "caught and propagated typed failures keep bounded arena capacity" {
    var prepare_arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer prepare_arena.deinit();
    const arena = prepare_arena.allocator();
    const source =
        \\error Trouble = Bad(text: Str)
        \\let payload = args[0]
        \\proc value(n: Int) [error] -> Result[Int, Trouble] {
        \\  return Err(Trouble.Bad(f"{payload}{n}"))
        \\}
        \\proc propagate(n: Int) [error] -> Result[Int, Trouble] { let item = value(n)?; return Ok(item) }
        \\let count = args[1].parse_int()?
        \\var index = 0
        \\while index < count {
        \\  match propagate(index) {
        \\    Ok(item) => let _ = item
        \\    Err(Trouble.Bad {text}) => let _ = text
        \\  }
        \\  index += 1
        \\}
        \\
    ;
    const p = try zxsh.prepare(arena, "t.xsh", source, .run);
    try testing.expect(p == .program);
    const large = try arena.alloc(u8, 8192);
    @memset(large, 'x');
    const small_capacity = try typedErrorArenaCapacity(p, "x", "16");
    const large_capacity = try typedErrorArenaCapacity(p, large, "512");
    try testing.expect(large_capacity <= small_capacity + 65536);
}

test "every allocation failure during a run leaves nothing allocated" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const text =
        \\proc fail_once(n: Int) -> Result[Unit] { return error.fail(f"failure {n}") }
        \\proc fail_nested(n: Int) -> Result[Unit] { fail_once(n)? }
        \\proc label(n: Int) -> Str {
        \\  f"item {n}"
        \\}
        \\var names: List[Str] = []
        \\var i = 0
        \\while i < 4 {
        \\  names += [label(i)]
        \\  let _ = error.fail(f"failure {i}")
        \\  let _ = fail_nested(i)
        \\  i += 1
        \\}
        \\assert "a\nb".lines() == ["a", "b"]
        \\assert b" a\nb ".trim().lines() == [b"a", b"b"]
        \\assert (b"abc" |> bytes.chunks(2)) == [b"ab", b"c"]
        \\let raw_name = bytes.concat([b"a", b"\xff"]) as Path
        \\let alias_name = fp"{raw_name}"
        \\let again_name = alias_name.bytes() as Path
        \\assert again_name.display() == "a�"
        \\let parsed_json = "{\"items\":[{\"id\":\"ok\"}]}\n" |> json.lines()
        \\assert json.get(parsed_json[0], ["items", 0, "id"])? == "ok"
        \\let repeated = ["left", "left"] |> repeat(2)
        \\let unique = set.from(repeated)
        \\let zipped = unique |> zip(["right"])
        \\assert zipped == [{left: "left", right: "right"}]
        \\let batches = repeated |> shuffle(seed: -1) |> batch(count: 3, max_bytes: 8)
        \\assert batches == [["left", "left"], ["left", "left"]]
        \\assert "aaaaa".replace("aa", with: "x") == "xxa"
        \\assert "é€".replace("", with: "|") == "|é|€|"
        \\assert "straße ﬃ".upper() == "STRASSE FFI"
        \\assert "a,,b".split(",") == ["a", "", "b"]
        \\assert "aé🙂".split("", 1) == ["a", "é🙂"]
        \\assert "ΟΣ İ".lower() == "ος i̇"
        \\assert names.join("|") == "item 0|item 1|item 2|item 3"
        \\let alias = names
        \\names += alias
        \\let row = {label: names[0], cells: [1, 2]}
        \\let rows = [row, {label: "b", cells: [3]}]
        \\assert rows[0] == row
        \\pure wrapped() -> Result[List[Int]] { [1, 2] }
        \\proc main() [env, error, io] {
        \\  let _ = wrapped()?
        \\  let size = env.int("XSH_LIST_APPEND_SIZE", 128)?
        \\  var items: List[Int] = []
        \\  var index = 0
        \\  while index < size {
        \\    items += [index]
        \\    index += 1
        \\  }
        \\  print f"{items.len()} {items.get(size - 1)?} {names.len()} {names.get(7)?}"
        \\}
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "t.xsh", text, .run);
    try testing.expect(p == .program);
    var heap = test_heap.init();
    defer _ = heap.deinit();
    try testing.checkAllAllocationFailures(heap.allocator(), runUnderAllocator, .{ p, 0 });
}

test "allocation failure releases map values and comprehension output" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\pure copy(items: NonEmpty[Str]) { [item for item in items] }
        \\let items: Map[Str] = {z: "last", a: "first"}
        \\let values = items.values()
        \\let copied: NonEmpty[Str] = copy([values[0], values[1]])
        \\assert copied.last() == "last"
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "comprehension.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "allocation failure preserves returned stream ownership" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\error SourceFailure = Missing(message: Str) : NotFound
        \\var closed = 0
        \\stream input() [error] -> Stream[Int] { defer { closed += 1 }; yield 1; yield 2 }
        \\proc source(fail: Bool) [error] -> Result[Stream[Int], SourceFailure] {
        \\  if fail { Err(.Missing(message: "missing")) } else { Ok(input()) }
        \\}
        \\proc copy(value, fail: Bool) [error] { [value + item for item in source(fail)] }
        \\let missing = copy(3, true)
        \\match missing { Err(problem) => assert problem.message == "missing"; Ok(_) => assert false }
        \\let items = copy(3, false)?
        \\assert items == [4, 5]
        \\assert closed == 1
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "stream-result.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
    const fault = try zxsh.prepare(arena_state.allocator(), "stream-fault.xsh",
        \\error SourceFailure = Missing(message: Str) : NotFound
        \\var closed = 0
        \\stream input() [error] -> Stream[Int] { defer { closed += 1 }; yield 1; yield 2 }
        \\proc source() [error] -> Result[Stream[Int], SourceFailure] { Ok(input()) }
        \\proc copy(value) [error] { [{ let _ = [value][4]; value } for item in source()] }
        \\let _ = copy(3)
    , .run);
    try testing.expect(fault == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ fault, 3 });
}

test "fallible streams refuse unverified ownership paths" {
    const cases = [_]struct { source: []const u8, message: []const u8 }{
        .{ .source =
            \\error SourceFailure = Missing(message: Str) : NotFound
            \\stream input() -> Stream[Int] { yield 1 }
            \\proc source() -> Result[Stream[Int], SourceFailure] { Ok(input()) }
            \\let value = source()
        , .message = "outside direct iteration" },
        .{ .source =
            \\error SourceFailure = Missing(message: Str) : NotFound
            \\stream input() -> Stream[Int] { yield 1 }
            \\proc source() -> Result[Stream[Int], SourceFailure] {
            \\  let stored: Result[Stream[Int], SourceFailure] = Ok(input())
            \\  stored
            \\}
        , .message = "storing a fallible stream" },
    };
    for (cases) |case| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        switch (try zxsh.prepare(arena_state.allocator(), "stream-result.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                const refused = for (result.diagnostics) |diagnostic| {
                    if (std.mem.eql(u8, diagnostic.code, "zxsh.unsupported") and std.mem.indexOf(u8, diagnostic.message, case.message) != null) break true;
                } else false;
                try testing.expect(refused);
            },
        }
    }
}

test "allocation failure releases observed typed failures and live inputs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\var closed = 0
        \\error Refusal = Rejected(message: Str)
        \\stream input() { defer { closed += 1 }; yield 1; yield 2 }
        \\proc reject(value: Int) -> Result[Unit, Refusal] {
        \\  Err(Refusal.Rejected(message: f"rejected {value}"))
        \\}
        \\proc consume() -> Result[List[Int]] { input() |> tee(reject) }
        \\let recovered = try { consume()? }
        \\assert recovered is Err(Refusal.Rejected)
        \\assert closed == 1
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "observe.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "allocation failures during nested cleanup release retained values" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const text =
        \\proc work(n: Int) -> Str {
        \\  var value = f"value {n}"
        \\  defer { print $value }
        \\  if n > 0 { defer { let _ = work(n - 1) } }
        \\  value = f"final {n}"
        \\  value
        \\}
        \\let _ = work(4)
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "t.xsh", text, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
    const failing = try zxsh.prepare(arena_state.allocator(), "t.xsh",
        "proc work() [error] -> Result[Str] { defer { assert false }; \"value\" }\nlet _ = work() ?? \"fallback\"\n", .run);
    try testing.expect(failing == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ failing, 0 });
    const terminal = try zxsh.prepare(arena_state.allocator(), "t.xsh",
        \\proc work(tag: Str) [error] -> Result[Unit] { return error.fail(f"failure {tag}") }
        \\defer { print "last" }
        \\defer { let zero = 0; let _ = 1 / zero }
        \\let failure = work("one")
        \\failure?
        \\
    , .run);
    try testing.expect(terminal == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ terminal, 3 });
    const propagated_cleanup = try zxsh.prepare(arena_state.allocator(), "t.xsh",
        \\proc cleanup() [error] -> Result[Unit] { fail "secondary" }
        \\proc work() [error] -> Result[Int] {
        \\  defer { cleanup()? }
        \\  fail "primary"
        \\}
        \\work()?
        \\
    , .run);
    try testing.expect(propagated_cleanup == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ propagated_cleanup, 3 });
}

test "the verifier refuses a malformed type table" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, list_append_scaling);
    {
        // A list whose item is itself: a cycle interning cannot build.
        var descs = try arena.dupe(ir.types.Desc, p.types);
        const last: ir.Type = @enumFromInt(descs.len - 1);
        descs[descs.len - 1] = .{ .list = last };
        var m = p;
        m.types = descs;
        try expectRejected(arena, m, "a list of an invalid item type");
    }
    {
        var m = try Mutable.init(arena, p);
        m.slot_types[0] = @enumFromInt(p.types.len + 3);
        try expectRejected(arena, m.program(), "a slot type outside the type table");
    }
    {
        var m = p;
        m.types = p.types[0..3];
        try expectRejected(arena, m, "lacks the predefined types");
    }
}

test "enum display requires a wire mapping and prints its text" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "enum State: Str { First = \"wire\" }\nprint $First\n";
    const ran = try runCounted(arena, source, &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("wire\n", ran.stdout);
    try expectFirstCode(arena, "enum State { First }\nprint $First\n", "check.display-conversion");
}

test "wire enums display in mixed command words only" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "case.xsh", .data =
        \\enum Level: Str { Low = "low", High = "high" }
        \\let level: Level = .Low
        \\run echo level-${level}
        \\
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    var env: std.process.Environ.Map = .init(arena);
    try env.put("PATH", "/usr/bin:/bin:/usr/sbin:/sbin");
    const ran = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
        .environ_map = &env,
    });
    if (ran.term != .exited or ran.term.exited != 0) std.debug.print("{s}", .{ran.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, ran.term);
    try testing.expectEqualStrings("level-low\n", ran.stdout);
    try expectFirstCode(arena, "enum Level: Str { Low = \"low\" }\nlet level: Level = .Low\nrun echo ${level}\n", "check.argv-conversion");
    try expectFirstCode(arena, "enum Level { Low }\nlet level: Level = .Low\nrun echo level-${level}\n", "check.argv-conversion");
}

test "the verifier rejects malformed enum wire mappings" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const program = try prepared(arena, "enum State: Str { First = \"one\", Second = \"two\" }\nlet item: State = First\n");
    const descs = try arena.dupe(ir.types.Desc, program.types);
    const index = for (descs, 0..) |descriptor, i| {
        if (descriptor == .enumeration) break i;
    } else return error.TestUnexpectedResult;
    var malformed = program;
    malformed.types = descs;
    descs[index].enumeration.wire_values = &.{"one"};
    try expectRejected(arena, malformed, "an enum with mismatched wire values");
    descs[index].enumeration.wire_values = &.{ "same", "same" };
    try expectRejected(arena, malformed, "an enum with repeated wire values");
    descs[index].enumeration.wire_values = &.{ "\xff", "two" };
    try expectRejected(arena, malformed, "an enum with invalid UTF-8 wire values");
}

test "the verifier rejects a malformed regex constant" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var p = try prepared(arena, "let r = rx\"a\"\n");
    const strings = try arena.dupe([]const u8, p.strings);
    for (strings) |*item| if (std.mem.eql(u8, item.*, "a")) { item.* = "["; };
    p.strings = strings;
    try expectRejected(arena, p, "bad regex pattern");
}

test "the verifier rejects invalid UTF-8 in a string constant" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var p = try prepared(arena, "let s = \"x\"\n");
    const strings = try arena.dupe([]const u8, p.strings);
    for (strings) |*item| if (std.mem.eql(u8, item.*, "x")) { item.* = "\xff"; };
    p.strings = strings;
    try expectRejected(arena, p, "bad UTF-8 string");
}

test "the verifier rejects unsigned list checks on other item types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let text = [\"x\"]\nlet numbers: List[UInt] = [1]\n");
    var m = try Mutable.init(arena, p);
    const check = m.find(0, .require_uint_list);
    m.code[check].b = m.code[m.find(0, .list_new)].a;
    try expectRejected(arena, m.program(), "bad require_uint_list");
}

test "the verifier rejects filesystem entry checks on other item types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let text = [\"x\"]\nlet entries: List[FsEntry] = []\n");
    var m = try Mutable.init(arena, p);
    const check = m.find(0, .require_fs_entry_list);
    m.code[check].a = m.code[m.find(0, .list_new)].a;
    try expectRejected(arena, m.program(), "bad require_fs_entry_list");
}

test "the verifier rejects unsigned schema propagation outside Result functions" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let values: Map[UInt, Str] = {[0]: \"value\"}\n");
    var m = try Mutable.init(arena, p);
    m.code[m.find(0, .require_uint_schema)].c = 1;
    try expectRejected(arena, m.program(), "bad require_uint_schema");
}

test "the verifier binds worker propagation to the parent recovery" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\error ItemError = Stop(item: Int)
        \\pure classify(item: Int) -> Result[Int, ItemError] { Err(ItemError.Stop(item)) }
        \\let outcome = try { [1, 2] |> par-map(jobs: 2) { |item| classify(item)? } }
        \\
    );
    {
        var m = try Mutable.init(arena, p);
        const worker = m.code[m.find(0, .par_map)].d;
        m.functions[worker].worker_recovery = null;
        try expectRejected(arena, m.program(), "bad recovery control flow");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .recovery_begin)].op = .scope_enter;
        try expectRejected(arena, m.program(), "bad recovery control flow");
    }
    {
        var m = try Mutable.init(arena, p);
        const worker = m.code[m.find(0, .par_map)].d;
        m.functions[worker].worker_recovery = .unit;
        try expectRejected(arena, m.program(), "bad worker recovery type");
    }
}

test "parallel nominal recovery releases worker results" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\error ItemError = Stop(message: Str)
        \\pure classify(item: Int) -> Result[Int, ItemError] {
        \\  if item == 2 { Err(ItemError.Stop(f"value {item}")) } else { item }
        \\}
        \\for iteration in [1, 2, 3, 4, 5] {
        \\  let result = try { [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? } }
        \\  assert result is Err(ItemError.Stop {message: "value 2"})
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "recovered parallel callbacks refuse effects before execution" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\error ItemError = Stop(item: Int)
        \\proc classify(item: Int) [io] -> Result[Int, ItemError] { print "effect"; Err(ItemError.Stop(item)) }
        \\let outcome = try { [1, 2] |> par-map(jobs: 2) { |item| classify(item)? } }
        \\
    ;
    const result = try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run);
    switch (result) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| {
            var unsupported = false;
            for (rejected.diagnostics) |diagnostic| {
                if (std.mem.eql(u8, diagnostic.code, "zxsh.unsupported")) unsupported = true;
            }
            try testing.expect(unsupported);
        },
    }
}

test "indexed completion owns normalized errors across specializations" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\pure reject(value: Str) -> Result[Str, Str] { Err(value) }
        \\proc page(items, key: Int) { reject(items[key])? }
        \\let values: Map[UInt, Str] = {[0]: "declined"}
        \\let typed: Result[Str, Str] = page(["typed"], 0)
        \\let normalized: Result[Str, Error] = page(values, 0)
        \\let invalid: Result[Str, Error] = page(values, -1)
        \\assert typed is Err("typed")
        \\if let Err(error) = normalized { assert error.message == "declined" } else { assert false }
        \\if let Err(error) = invalid { assert error.message == "schema check failed: expected UInt, found Int" } else { assert false }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "the verifier rejects unsigned record checks on unrelated types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "type R = {x: UInt}\nlet text = \"x\"\nlet r: R = {x: 1}\n");
    var m = try Mutable.init(arena, p);
    const check = m.find(0, .require_uint_record);
    m.code[check].b = m.code[m.find(0, .const_str)].a;
    try expectRejected(arena, m.program(), "bad require_uint_record");
}

test "the verifier rejects incompatible unsigned record fields" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "type R = {x: UInt}\nlet text = {x: \"x\"}\nlet r: R = {x: 1}\n");
    var m = try Mutable.init(arena, p);
    const check = m.find(0, .require_uint_record);
    m.code[check].b = m.code[m.find(0, .record_new)].a;
    try expectRejected(arena, m.program(), "bad require_uint_record");
}

test "ignored Results report the reference diagnostic" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\pure value() -> Result[Int] { 1 }
        \\value()
        \\print "later"
        \\
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.ignored-result", r.diagnostics[0].code);
            try testing.expectEqualStrings("ignored Result value", r.diagnostics[0].message);
            try testing.expectEqualStrings("this Result[Int, Error] is dropped; handle it with `?` or `??`, or discard it with `let _ = ...`", r.diagnostics[0].label);
            try testing.expect(r.diagnostics[0].help == null);
        },
    }
}

test "the verifier checks broad propagation against its recovery boundary" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena,
        \\error OuterError = Bad
        \\pure number() -> Result[Int] { Ok(2) }
        \\pure unit() -> Result[Unit] { Ok() }
        \\proc recover() [error] -> Result[Int, OuterError] {
        \\  let outcome = try { unit()?; number()? }
        \\  Ok(outcome ?? 0)
        \\}
        \\unit()?
        \\assert recover()? == 2
    );
    const recover: u32 = for (p.functions, 0..) |function, index| {
        if (std.mem.eql(u8, function.name, "recover")) break @intCast(index);
    } else return error.TestUnexpectedResult;

    for ([_]ir.Op{ .result_unwrap, .result_propagate }) |op| {
        var m = try Mutable.init(arena, p);
        const inside = m.find(recover, op);
        const outside = m.find(0, op);
        try testing.expectEqual(@as(u32, 1), m.code[inside].d);
        try testing.expectEqual(ir.none, m.code[outside].d);

        m.code[inside].d = ir.none;
        try expectRejected(arena, m.program(), "untyped error cannot propagate to a typed return");
        m.code[inside].d = ir.retry_propagation;
        try expectRejected(arena, m.program(), "bad recovery control flow");
        m.code[inside].d = 1;
        m.code[outside].d = 1;
        try expectRejected(arena, m.program(), "bad recovery control flow");
    }
}

test "the verifier confines Path conversion failures to their error domain" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\proc typed() [error] -> Result[Path, Str] { return Ok(p"valid") }
        \\proc convert(value: Str) [error] -> Result[Path] { return Ok(value as Path) }
        \\
    );
    {
        var m = try Mutable.init(arena, p);
        m.functions[2].ret = m.functions[1].ret;
        try expectRejected(arena, m.program(), "path conversion cannot propagate into a typed result");
    }
    {
        var m = try Mutable.init(arena, p);
        m.functions[2].kind = .pure;
        m.functions[2].ret = .path;
        try expectRejected(arena, m.program(), "a pure function propagates without a Result");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(2, .path_convert)].d = 1;
        try expectRejected(arena, m.program(), "bad recovery control flow");
    }
}

test "the verifier rejects invalid Result construction and propagation" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\pure value() -> Result[Int] { 2 }
        \\print ${value()?}
        \\
    );
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(1, .result_ok);
        m.code[at].b = ir.none;
        try expectRejected(arena, m.program(), "bad result success");
    }
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(0, .result_unwrap);
        m.code[at].span = @intCast(p.spans.len - 1);
        try expectRejected(arena, m.program(), "bad result unwrapping");
    }
}

test "the verifier rejects invalid typed error construction and projection" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\error Trouble = Bad(code: Int)
        \\proc value() [error] -> Result[Int, Trouble] { return Err(Trouble.Bad(7)) }
        \\match value() {
        \\  Ok(item) => print $item
        \\  Err(Trouble.Bad {code}) => print $code
        \\}
        \\
    );
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(0, .error_field);
        m.code[at].c = 1;
        try expectRejected(arena, m.program(), "bad error field projection");
    }
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(0, .result_error_value);
        m.code[at].span = ir.none;
        try expectRejected(arena, m.program(), "bad typed error projection");
    }
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(1, .result_error);
        m.code[at].b = m.code[m.find(1, .const_int)].a;
        try expectRejected(arena, m.program(), "bad typed result failure");
    }
}

test "typed error projection failure is controlled when the runtime variant is wrong" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\error Trouble = Missing(tool: Str) | Failed(code: Int, stage: Str)
        \\pure missing() -> Result[Str, Trouble] { Err(Trouble.Missing("tool")) }
        \\let message = match missing() { Err(Trouble.Failed{code, stage}) => f"{code}:{stage}" else => "other variant" }
        \\print $message
        \\
    );
    var m = try Mutable.init(arena, p);
    const variant_test = m.find(0, .is_result_error_variant);
    m.code[variant_test].d = 0;
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, m.program()));
    const status, const stderr = try execute(arena, m.program());
    try testing.expectEqual(@as(u8, 3), status);
    try testing.expect(std.mem.indexOf(u8, stderr, "typed error field projection used the wrong variant") != null);
}

test "the verifier confines typed failure propagation outside entry" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\error Trouble = Bad(message: Str)
        \\proc value() [error] -> Result[Int, Trouble] { Ok(1) }
        \\proc relay() [error] -> Result[Int, Trouble] { return Ok(value()?) }
        \\
    );
    var m = try Mutable.init(arena, p);
    m.functions[2].ret = .unit;
    try expectRejected(arena, m.program(), "typed error cannot propagate to the return type");
}

test "the verifier rejects an untyped error propagating into a typed Result" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\error Trouble = Bad(code: Int)
        \\proc typed() [error] -> Result[Int, Trouble] { return Ok(1) }
        \\proc base() [error] -> Result[Int] { return Ok(2) }
        \\proc bridge() [error] -> Result[Int] { return base()? }
        \\
    );
    var m = try Mutable.init(arena, p);
    m.functions[3].ret = m.functions[1].ret;
    try expectRejected(arena, m.program(), "untyped error cannot propagate to a typed return");
}

test "a type view stays valid while later types are interned" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var table = try types.Table.init(arena);
    const family = try table.errorFamily(arena, .{ .module = 0, .name = "Trouble", .variants = &.{.{ .name = "Bad", .fields = &.{.{ .name = "code", .ty = .int }} }} });
    const closed = try table.list(arena, family);
    const open = try table.variable(arena, 0);
    const view = table.view();
    var nested: types.Type = .int;
    for (1..200) |id| {
        _ = try arena.create(u64);
        _ = try table.list(arena, try table.variable(arena, @intCast(id)));
        nested = try table.list(arena, nested);
    }
    try testing.expectEqual(family, view.item(closed));
    try testing.expect(view.containsTypedError(closed));
    try testing.expectEqual(@as(u32, 0), view.desc(open).variable);
    try testing.expect(!view.containsTypedError(open));
}

test "builtin error families cannot be redeclared" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const declarations = [_][]const u8{
        "error ArchiveError =\n  Unsafe(entry: Path, format: Str) | Open(target: Path)\n" ++
            "proc open() -> Result[Unit, ArchiveError] { return Err(ArchiveError.Open(p\"missing.tar\")) }\n",
        "type CodecError = Str\n",
    };
    const spans = [_][]const u8{ "Unsafe(entry: Path, format: Str)", "type CodecError = Str" };
    for (declarations, spans) |source, span| {
        const result = try zxsh.prepare(arena, "t.xsh", source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqual(@as(usize, 1), result.rejected.diagnostics.len);
        const diagnostic = result.rejected.diagnostics[0];
        try testing.expectEqualStrings("check.duplicate-name", diagnostic.code);
        try testing.expectEqualStrings(span, result.rejected.source.slice(diagnostic.span));
    }
}

test "every archive call fails with the one ArchiveError family" {
    const host = @import("host.zig");
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var table = try types.Table.init(arena);
    const family = try @import("archive_codec.zig").errorType(&table, arena);
    for ([_]host.Call{ .archive_compress, .archive_decompress, .archive_decompress_bytes, .archive_list, .archive_extract }) |call| {
        const result = try host.resultType(call.signature(), &table, arena);
        try testing.expectEqual(family, table.view().desc(result).typed_result.failure);
    }
    const fields = table.view().desc(family).error_family.variants[0].fields;
    try testing.expectEqual(@as(usize, 4), fields.len);
    for (fields, [_][]const u8{ "message", "format", "entry", "offset" }) |field, name| try testing.expectEqualStrings(name, field.name);
}

test "an exported value built from an unresolved generic call is rejected in its module" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\##! State with an unresolved result.
        \\## Return the input unchanged.
        \\export pure keep(value) { value }
        \\## The exported result.
        \\export let value = keep([])
        \\print $value.len()
        \\
    ;
    const result = try zxsh.prepare(state.allocator(), "t.xsh", source, .run);
    try testing.expect(result == .rejected);
    try testing.expectEqual(@as(usize, 1), result.rejected.diagnostics.len);
    try testing.expectEqualStrings("check.local-inference", result.rejected.diagnostics[0].code);
}

test "a wide record type sorts its fields in n log n comparisons" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var table = try types.Table.init(arena);
    const width = types.max_type_size - 1;
    const fields = try arena.alloc(types.Field, width);
    for (fields, 0..) |*field, index| field.* = .{ .name = try std.fmt.allocPrint(arena, "f{d}", .{index}), .ty = .int };
    const wide = (try table.record(arena, fields)).?;
    try testing.expect(!table.exceedsTypeSize(wide));
    try testing.expect(table.field_comparisons <= 20 * @as(u64, width));
    const sorted = table.view().desc(wide).record;
    for (sorted[1..], sorted[0 .. sorted.len - 1]) |field, previous| try testing.expect(std.mem.order(u8, previous.name, field.name) == .lt);
}

test "typed error detection stays linear on shared type graphs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var table = try types.Table.init(arena);
    const family = try table.errorFamily(arena, .{ .module = 0, .name = "Trouble", .variants = &.{.{ .name = "Bad", .fields = &.{.{ .name = "code", .ty = .int }} }} });
    var ordinary: types.Type = .int;
    var typed: types.Type = family;
    for (0..35) |_| {
        ordinary = (try table.record(arena, &.{ .{ .name = "left", .ty = ordinary }, .{ .name = "right", .ty = ordinary } })).?;
        typed = (try table.record(arena, &.{ .{ .name = "left", .ty = typed }, .{ .name = "right", .ty = typed } })).?;
    }
    try testing.expect(table.assignable(ordinary, .any));
    try testing.expect(!table.assignable(typed, .any));
    try testing.expect(table.assignable(ordinary, .erased_record));
    try testing.expect(table.assignable(typed, .erased_record));
    const descriptors = try arena.alloc(ir.types.Desc, table.descs.items.len);
    for (table.descs.items, descriptors) |descriptor, *out| out.* = switch (descriptor) {
        .scalar => .scalar,
        .record => |fields| .{ .record = fields },
        .error_family => |error_family| .{ .error_family = error_family },
        else => unreachable,
    };
    const flags = try arena.alloc(bool, descriptors.len);
    @memset(flags, false);
    const runtime: ir.types.View = .{ .descs = descriptors, .typed_errors = flags };
    for (descriptors, 0..) |descriptor, i| flags[i] = runtime.descriptorContainsTypedError(descriptor);
    try testing.expect(runtime.assignable(ordinary, .any));
    try testing.expect(!runtime.assignable(typed, .any));
    try testing.expect(runtime.assignable(ordinary, .erased_record));
    try testing.expect(runtime.assignable(typed, .erased_record));
}

test "the verifier rejects dynamic lookup of a typed failure inside a record" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\error Trouble = Bad(code: Int)
        \\type Envelope = {answer: Result[Int, Trouble]}
        \\proc read(hidden: Envelope, visible: Record) [] -> Result[Any] { return visible.get("answer") }
        \\
    );
    var m = try Mutable.init(arena, p);
    const at = m.find(1, .record_get);
    m.code[at].b = 0;
    try expectRejected(arena, m.program(), "record_get would erase a typed error or Result");
}

test "untyped assignment and dynamic field lookup refuse typed failures before execution" {
    const prefix =
        \\error Trouble = Bad(code: Int)
        \\proc bad() [error] -> Result[Int, Trouble] { return Err(Trouble.Bad(7)) }
        \\print before
        \\
    ;
    for ([_][]const u8{
        "let value: Any = bad()",
        "let value: Any = {answer: bad()}",
        "let field = \"answer\"\nlet value = {answer: bad()}.get(field)?",
    }) |body| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const source = try std.mem.concat(arena.allocator(), u8, &.{ prefix, body });
        switch (try zxsh.prepare(arena.allocator(), "test.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            },
        }
    }
}

test "a parse refusal remains visible beside a supported fallback handler" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "match 1 {}\nlet value = Ok(1) ?? { |_| 2 }\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
        },
    }
}

test "fold item shorthand reports its diagnostic once" {
    for ([_][]const u8{
        "let value = [1] |> fold(0) { |acc| acc + . }\n",
        "let value = [1] |> reduce(0) { . }\n",
    }) |source| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        switch (try zxsh.prepare(arena.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
                try testing.expectEqualStrings("check.stream-item", result.diagnostics[0].code);
            },
        }
    }
}

test "unsupported match forms remain refusals" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "let value: Result[Int, Str] = Err(\"details\")\nmatch value { Ok(item) => { print $item } Err(\"details\") => { print \"failure\" } }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expect(result.diagnostics.len != 0);
            for (result.diagnostics) |diagnostic| try testing.expectEqualStrings("zxsh.unsupported", diagnostic.code);
        },
    }
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "let value: Result[Int, Str] = Err(\"details\")\nlet result = match value { Err(\"details\") => true, Ok(is Timeout) => false, else => false }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
            try testing.expectEqualStrings("check.pattern-type", result.diagnostics[0].code);
        },
    }
}

test "typed Result callables refuse unrelated failure sources" {
    for ([_][]const u8{
        "error Trouble = Bad(code: Int)\nproc parsed() -> Result[Int] { 1 }\nproc value() [error] -> Result[Int, Trouble] { let v = parsed()?; return v }\n",
        "error Trouble = Bad(code: Int)\nproc value() [process, error] -> Result[Int, Trouble] { let _ = try { run \"false\" }; return 1 }\n",
    }) |source| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                try testing.expect(result.diagnostics.len != 0);
                try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
            },
        }
    }
}

test "a typed Result callable fails with a target-typed variant, not a message" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectFirstCode(arena, "error Trouble = Bad(code: Int)\nproc value() [error] -> Result[Int, Trouble] { fail \"bad\" }\n", "check.type-mismatch");
    const ran = try runCounted(arena, "error Trouble = Bad(code: Int) | Gone\nproc value(k: Int) [error] -> Result[Int, Trouble] {\n  if let Ok(x) = Ok(k) { fail .Bad(code: x) } else { fail .Gone() }\n}\nmatch value(3) {\n  Ok(_) => print \"ok\"\n  Err(e) => match e {\n    Trouble.Bad {code} => print $code\n    Trouble.Gone => print \"gone\"\n  }\n}\n", &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("3\n", ran.stdout);
}

test "pure assertions check the inferred result after the body" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure keep(value, allow: Bool) { assert allow; Ok(value) }
        \\assert keep(7, true)? == 7
        \\assert keep("rejected", false) is Err(_)
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectFirstCode(state.allocator(), "pure keep(x) { assert true; x }\n", "check.try-context");
}

test "typed Result assertions propagate only into AssertionError" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{
        "error Trouble = Bad(code: Int)\nproc value() [error] -> Result[Int, Trouble] { assert false; return 1 }\n",
        "proc value() -> Result[Int, Str] { assert false; return 1 }\n",
        "proc fail() -> Result[Unit, ProcessError] { assert false }\n",
    }) |source| try expectFirstCode(arena, source, "check.try-error");
    const ran = try runCounted(arena, "pure checked(value: Int) -> Result[Int, AssertionError] { assert value > 3; value }\nmatch checked(1) {\n  Ok(_) => print \"ok\"\n  Err(e) => print $e.message\n}\nassert checked(4)? == 4\n", &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("assertion failed: value > 3\nleft: 1\nright: 3\n", ran.stdout);
}

test "match completion carries the declared Result through conditional constructors" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc recover(r: Result[Int], again: Bool) -> Result[List[Int], Error] {
        \\  match r {
        \\    Ok(value) => Ok([value])
        \\    Err(failure) => if again { Ok([]) } else { Err(failure) }
        \\  }
        \\}
        \\assert recover(Ok(4), false)? == [4]
        \\assert recover(Err(error.failure("bad")), true)?.is_empty()
        \\assert (recover(Err(error.failure("bad")), false) ?? [9]) == [9]
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "an inferred procedure can finish with either Unit or a fallible Unit call" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc work() -> Result[Unit, Error] { fail "bad" }
        \\proc help() -> Unit { print "help" }
        \\proc dispatch(command: Str) [io, error] {
        \\  match command {
        \\    "work" => work()
        \\    else => help()
        \\  }
        \\}
        \\dispatch("help")
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("help\n", ran.stdout);
}

test "account host calls project a wider passwd entry before verification" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena,
        \\type Entry = {name: Str, password: Str, uid: Int, gid: Int, gecos: Str, home: Path, shell: Str}
        \\proc select(user: Entry) [fs, process, error, env, io] -> Result[Int] {
        \\  applet.su_session(user, false, false, null, "", [])?
        \\}
        \\type GroupEntry = {gid: Int, members: List[Str], name: Str, password: Str}
        \\proc apply(group: GroupEntry) [fs, error] { fs.chgrp(p"missing", group) }
    );
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, program));
}

test "an empty record branch does not close the alternate record schema" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\for term in ["", "vt100"] {
        \\  let env_record = if term == "" { {} } else { {TERM: term} }
        \\  print (json.encode(env_record)?)
        \\}
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("{}\n{\"TERM\":\"vt100\"}\n", ran.stdout);
    try expectDiagnostic(arena, "let x = if true { {a: 1} } else { {a: 1, b: 2} }\n", "check.schema-field");
}

test "object literals preserve null in Any fields and reject it in Str fields" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\type Object = Map[Str, Any]
        \\pure unavailable(name: Str) -> Object { {repository: name, default_branch: null} }
        \\let object = unavailable("demo")
        \\assert object["repository"].require(Str)? == "demo"
        \\assert object["default_branch"] == null
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectFirstCode(arena, "pure bad() -> Map[Str, Str] { {value: null} }\n", "check.type-mismatch");
}

test "a propagated Err has no success value to discard" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\proc checked(flag: Bool) -> Result[Int, Error] {
        \\  if flag { Err(error.failure("bad"))? }
        \\  Ok(2)
        \\}
        \\assert checked(false)? == 2
        \\assert (checked(true) ?? 7) == 7
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectFirstCode(arena, "proc checked(flag: Bool) -> Result[Int, Error] { if flag { Ok(3)? }; Ok(2) }\n", "check.ignored-result");
}

test "the verifier refuses malformed null instructions" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\let a: Int? = null
        \\let b = a ?? 3
        \\if a != null {
        \\  print ${a + b}
        \\}
        \\
    );
    {
        var m = try Mutable.init(arena, p);
        const unwrap = m.find(0, .unwrap);
        m.code[unwrap].span = ir.none;
        try expectRejected(arena, m.program(), "fallible instruction has no span");
    }
    {
        // Unwrapping a non-optional slot.
        var m = try Mutable.init(arena, p);
        const unwrap = m.find(0, .unwrap);
        m.code[unwrap].b = m.code[unwrap].a;
        try expectRejected(arena, m.program(), "bad unwrap");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .unwrap)].c = ir.unwrap_method_receiver;
        try expectRejected(arena, m.program(), "bad method receiver unwrap");
    }
    {
        // Storing null into an Int slot.
        var m = try Mutable.init(arena, p);
        const null_at = m.find(0, .const_null);
        m.code[null_at].a = m.code[m.find(0, .unwrap)].a;
        try expectRejected(arena, m.program(), "cannot hold null");
    }
}

test "the verifier refuses malformed record instructions" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\let r = {name: "a", count: 2}
        \\let key = "name"
        \\let lookup = r.get(key)
        \\let known = r.get("count")
        \\print ${r.count}
        \\
    );
    {
        var m = try Mutable.init(arena, p);
        m.extra[m.code[m.find(0, .record_new)].b] -= 1;
        try expectRejected(arena, m.program(), "does not give every field");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .field_get)].c = 7;
        try expectRejected(arena, m.program(), "bad field_get");
    }
    {
        var m = try Mutable.init(arena, p);
        const instruction = &m.code[m.find(0, .field_get_result)];
        instruction.a = instruction.b;
        try expectRejected(arena, m.program(), "bad field_get_result");
    }
    {
        var m = try Mutable.init(arena, p);
        const instruction = &m.code[m.find(0, .record_get)];
        instruction.c = instruction.b;
        try expectRejected(arena, m.program(), "bad record_get");
    }
    {
        // Swapping the two field values gives `count` a Str.
        var m = try Mutable.init(arena, p);
        const values = m.code[m.find(0, .record_new)].b;
        std.mem.swap(u32, &m.extra[values + 1], &m.extra[values + 2]);
        try expectRejected(arena, m.program(), "record_new field of the wrong type");
    }
}

test "the verifier refuses malformed place updates" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\var record = {value: 1}
        \\record.value = 2
        \\var values = [1]
        \\values[0] += 3
        \\var mapping: Map[Int] = {a: 1}
        \\mapping["a"] = 2
        \\
    );
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .field_set)].c = 9;
        try expectRejected(arena, m.program(), "bad field_set");
    }
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(0, .list_set);
        const args = m.code[at].b;
        m.extra[args + 2] = m.extra[args + 1];
        try expectRejected(arena, m.program(), "bad list_set");
    }
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(0, .map_set);
        const args = m.code[at].b;
        m.extra[args + 2] = m.extra[args + 1];
        try expectRejected(arena, m.program(), "bad map_set");
    }
    {
        var m = try Mutable.init(arena, p);
        const at = m.find(0, .list_place_get);
        m.code[at].c = m.code[at].b;
        try expectRejected(arena, m.program(), "bad list_place_get");
    }
}

test "the verifier refuses malformed list lookup results" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let values = [1]\nlet hit = values.get(0)\n");
    var m = try Mutable.init(arena, p);
    const instruction = &m.code[m.find(0, .list_get_result)];
    instruction.a = instruction.c;
    try expectRejected(arena, m.program(), "bad list_get_result");
}

test "list lookup results release success and failure values" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\let values: List[Str?] = [null, "item"]
        \\for index in [0, 1, 9, -1] {
        \\  let found = values.get(index) ?? "fallback"
        \\  assert found == found
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "the verifier refuses malformed union instructions" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\let a: Union[Int, Str] = 3
        \\if a is Int {
        \\  print ${a + 1}
        \\}
        \\
    );
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .is_type)].c = @intFromEnum(ir.Type.bool);
        try expectRejected(arena, m.program(), "not a member");
    }
    {
        // Narrowing the union to Bool, which it does not contain.
        var m = try Mutable.init(arena, p);
        const unwrap = m.find(0, .unwrap);
        m.slot_types[m.functions[0].slots.start + m.code[unwrap].a] = .bool;
        try expectRejected(arena, m.program(), "bad");
    }
}

test "the test runner reports a pass, a failure and a skip per test, each after the top level" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\let base = 2
        \\test t_pass { |ctx|
        \\  assert base == 2
        \\  assert ctx.name == "t_pass"
        \\}
        \\test t_fail {
        \\  assert base == 3
        \\}
        \\test t_skip {
        \\  test.skip("not here")?
        \\}
        \\test t_comparison_pass { test.eq(1, 1)? }
        \\test t_comparison_fail { test.eq(1, 2)? }
        \\
    ;
    const p = switch (try zxsh.prepare(arena, "t.xsh", text, .run)) {
        .program => |p| p,
        .rejected => return error.TestUnexpectedResult,
    };
    var outcomes: std.ArrayList(zxsh.eval.TestOutcome) = .empty;
    for (p.ir.functions, 0..) |f, index| {
        if (f.kind != .@"test") continue;
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        try outcomes.append(arena, try zxsh.eval.runTest(arena, .{
            .gpa = testing.allocator,
            .io = testing.io,
            .out = &out.writer,
            .err = &err.writer,
            .executable = "zxsht",
            .args = &.{},
            .env = &empty_env,
            .source = p.source,
        }, p.ir, @intCast(index), f.name));
    }
    try testing.expectEqual(@as(usize, 5), outcomes.items.len);
    try testing.expect(outcomes.items[0] == .passed);
    try testing.expect(outcomes.items[1] == .failed);
    try testing.expectEqualStrings("not here", outcomes.items[2].skipped);
    try testing.expect(outcomes.items[3] == .passed);
    try testing.expect(outcomes.items[4] == .failed);
}

test "scoped tests report propagated skips and failures while preserving caught errors" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", state.allocator());
    const outcomes = try runScriptTests(state.allocator(),
        \\proc require_feature() -> Result[Str, Error] {
        \\  test.skip("feature unavailable")
        \\  Ok("unexpected")
        \\}
        \\proc broken() -> Result[Str, Error] { error.fail("broken")?; Ok("unexpected") }
        \\test before_tempdir { |ctx|
        \\  let _ = require_feature()?
        \\  tempdir root at fp"{ctx.temp_root}/test" { assert false }?
        \\}
        \\test inside_env {
        \\  env ({X: "x"}) { let _ = require_feature()? }?
        \\}
        \\test before_env {
        \\  let _ = broken()?
        \\  env ({X: "x"}) { assert false }?
        \\}
        \\test caught {
        \\  env ({X: "x"}) {
        \\    assert broken() is Err(_)
        \\    assert require_feature() is Err(_)
        \\  }?
        \\}
        \\
    , root, .fromSeconds(5));
    try testing.expectEqual(@as(usize, 4), outcomes.len);
    try testing.expectEqualStrings("feature unavailable", outcomes[0].skipped);
    try testing.expectEqualStrings("feature unavailable", outcomes[1].skipped);
    try testing.expect(outcomes[2] == .failed);
    try testing.expect(outcomes[3] == .passed);
}

/// Runs each test of `text` with `/bin/sh` standing in for zxsh, in a fresh
/// temporary root under `root`, with time limit `limit`.
fn runScriptTests(arena: std.mem.Allocator, text: []const u8, root: []const u8, limit: std.Io.Duration) ![]zxsh.eval.TestOutcome {
    return runScriptTestsRecording(arena, text, root, limit, null);
}

test "native test deadlines interrupt evaluation and preserve cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const source =
        \\test expires { |ctx|
        \\  defer { print "cleanup" }
        \\  test.timeout(ctx, 10ms)
        \\  while true { let n = 1 }
        \\}
        \\test extends { |ctx|
        \\  test.timeout(ctx, 0ms)
        \\  test.timeout(limit: 1s, ctx: ctx)
        \\  assert true
        \\}
        \\test disabled { |ctx|
        \\  test.timeout(ctx, 0ms)
        \\  var n = 0
        \\  while n < 5 { n += 1 }
        \\}
        \\
    ;
    const p = try prepared(arena, source);
    var count: usize = 0;
    for (p.functions, 0..) |f, index| {
        if (f.kind != .@"test") continue;
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        var clock = zxsh.eval.TestClock.init(testing.io, if (count == 2) null else .fromSeconds(1));
        const outcome = try zxsh.eval.runTest(arena, .{
            .gpa = testing.allocator, .io = testing.io, .out = &out.writer, .err = &err.writer,
            .executable = "zxsht", .args = &.{}, .env = &empty_env,
            .source = try zxsh.Source.init(arena, "t.xsh", source),
            .scripts = .{ .xsh_bin = "/bin/sh", .temp_root = root, .deadline = clock.deadline(), .clock = &clock },
        }, p, @intCast(index), f.name);
        if (count == 0) {
            try testing.expect(outcome == .timed_out);
            try testing.expectEqualStrings("cleanup\n", out.written());
        } else try testing.expect(outcome == .passed);
        count += 1;
    }
    try testing.expectEqual(@as(usize, 3), count);
}

test "a retry delay detects a shortened native deadline before the supervisor polls" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const source =
        \\error Again = Failed(message: Str)
        \\pure attempt(n: Int) -> Result[Int, Again] {
        \\  if n == 1 { return Err(Again.Failed(message: "again")) }
        \\  Ok(n)
        \\}
        \\test expires_in_delay { |ctx|
        \\  defer { print "cleanup" }
        \\  test.timeout(ctx, 30ms)
        \\  var tries = 0
        \\  let result = retry [3s] { tries += 1; attempt(tries)? }
        \\  print "retried"
        \\  assert tries == 2
        \\}
        \\test sequel { |ctx|
        \\  var tries = 0
        \\  let result = retry [1ms] { tries += 1; attempt(tries)? }
        \\  let value = result ?? 0
        \\  assert value == 2
        \\}
        \\
    ;
    const p = try prepared(arena, source);
    const started = std.Io.Clock.Timestamp.now(testing.io, .awake);
    var count: usize = 0;
    for (p.functions, 0..) |f, index| {
        if (f.kind != .@"test") continue;
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        var clock = zxsh.eval.TestClock.init(testing.io, .fromSeconds(2));
        // Leave the supervisor between polls for the duration of this test.
        clock.supervised = true;
        const outcome = try zxsh.eval.runTest(arena, .{
            .gpa = testing.allocator, .io = testing.io, .out = &out.writer, .err = &err.writer,
            .executable = "zxsht", .args = &.{}, .env = &empty_env,
            .source = try zxsh.Source.init(arena, "t.xsh", source),
            .scripts = .{ .xsh_bin = "/bin/sh", .temp_root = root, .deadline = clock.deadline(), .clock = &clock },
        }, p, @intCast(index), f.name);
        if (count == 0) {
            try testing.expect(outcome == .timed_out);
            try testing.expectEqual(std.Io.Duration.fromMilliseconds(30), outcome.timed_out);
            try testing.expectEqualStrings("cleanup\n", out.written());
        } else try testing.expect(outcome == .passed);
        count += 1;
    }
    const elapsed = std.Io.Clock.Timestamp.untilNow(started, testing.io).raw;
    try testing.expect(elapsed.nanoseconds < std.Io.Duration.fromSeconds(2).nanoseconds);
    try testing.expectEqual(@as(usize, 2), count);
}

test "native test deadline kills and reaps a command process group" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const pid_path = try std.fs.path.join(arena, &.{ root, "child.pid" });
    const source = try std.fmt.allocPrint(arena,
        \\test child {{ |ctx|
        \\  test.timeout(ctx, 500ms)
        \\  run PATH=/bin:/usr/bin:/usr/sbin:/sbin sh -c "sleep 30 & echo $! > '{s}'; wait"
        \\}}
        \\
    , .{pid_path});
    const p = try prepared(arena, source);
    const index = for (p.functions, 0..) |function, i| {
        if (function.kind == .@"test") break i;
    } else return error.TestUnexpectedResult;
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var clock = zxsh.eval.TestClock.init(testing.io, .fromSeconds(2));
    const outcome = try zxsh.eval.runTest(arena, .{
        .gpa = testing.allocator, .io = testing.io, .out = &out.writer, .err = &err.writer,
        .executable = "zxsht", .args = &.{}, .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
        .scripts = .{ .xsh_bin = "/bin/sh", .temp_root = root, .deadline = clock.deadline(), .clock = &clock },
    }, p, @intCast(index), "child");
    try testing.expect(outcome == .timed_out);
    const contents = try tmp.dir.readFileAlloc(testing.io, "child.pid", arena, .limited(32));
    const pid = try std.fmt.parseInt(std.posix.pid_t, std.mem.trim(u8, contents, " \n"), 10);
    const signal: std.posix.SIG = @enumFromInt(0);
    for (0..50) |_| {
        const rc = std.c.kill(pid, signal);
        if (std.c.errno(rc) == .SRCH) return;
        try testing.io.sleep(.fromMilliseconds(20), .awake);
    }
    return error.TestChildDidNotExit;
}

test "copy_file preserves refused procfs offload and reads through EOF" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    std.Io.Dir.cwd().access(testing.io, "/proc/version", .{}) catch return error.SkipZigTest;
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "copy.xsh", .data =
        \\let proc_root = fs.open_root(p"/proc")?
        \\let expected = proc_root.read_bytes(p"version")?
        \\for sparse in ["auto", "never", "always"] {
        \\  let dest = Path(sparse)
        \\  let report = fs.copy_file(p"/proc/version", dest, sparse:, reflink: "auto")?
        \\  if sparse == "always" { assert report.offload_error == null } else { assert report.offload_error?.errno == 18 }
        \\  assert report.method == "read_write"
        \\  assert report.bytes == expected.len()
        \\  assert dest.read_bytes()? == expected
        \\}
        \\
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const ran = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "copy.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, ran.term);
}

test "copy_file cancels stalled input and removes only newly created outputs" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    for ([_]std.posix.SIG{ .TERM, .INT }) |signal| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
        const fifo = try std.fs.path.joinZ(arena, &.{ root, "input" });
        const existed = signal == .INT;
        if (existed) try tmp.dir.writeFile(testing.io, .{ .sub_path = "out", .data = "original" });
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "copy.xsh", .data =
            \\fs.mkfifo(p"input", 0o600)
            \\let _ = fs.copy_file(p"input", p"out")?
            \\
        });
        var child = try process.Child.spawn(testing.allocator, testing.io, .{
            .argv = &.{ tool, "copy.xsh" }, .cwd = root,
            .stdin = .ignore, .stdout = .ignore, .stderr = .ignore,
        });
        defer child.deinit(testing.io);
        // Keep the FIFO open so only cancellation can wake the second read.
        const writer = for (0..500) |_| {
            const fd = std.c.open(fifo, .{ .ACCMODE = .RDWR, .CLOEXEC = true });
            if (fd >= 0) break fd;
            if (std.posix.errno(fd) != .NOENT or child.tryWait() != null) return error.TestUnexpectedResult;
            try testing.io.sleep(.fromMilliseconds(10), .awake);
        } else return error.TestUnexpectedResult;
        defer _ = std.c.close(writer);
        try testing.expectEqual(@as(isize, 3), std.c.write(writer, "abc", 3));
        for (0..500) |_| {
            if (tmp.dir.statFile(testing.io, "out", .{})) |stat| {
                if (stat.size == 3) break;
            } else |err| if (err != error.FileNotFound) return err;
            try testing.io.sleep(.fromMilliseconds(10), .awake);
        } else return error.TestUnexpectedResult;
        try testing.expect(child.signal(@intCast(@intFromEnum(signal))));
        const term = try child.wait(testing.io, .{ .duration = .{ .raw = .fromSeconds(3), .clock = .awake } });
        try testing.expectEqual(process.Term{ .exited = 3 }, term orelse return error.TestUnexpectedResult);
        if (existed) {
            try testing.expectEqualStrings("abc", try tmp.dir.readFileAlloc(testing.io, "out", arena, .limited(32)));
        } else try testing.expectError(error.FileNotFound, tmp.dir.statFile(testing.io, "out", .{}));
    }
}

test "native signal waits for child publication and claims the whole group" {
    var clock = zxsh.eval.TestClock.init(testing.io, null);
    try testing.expect(clock.beginChildLaunch());
    var normal = try process.Child.spawn(testing.allocator, testing.io, .{
        .argv = &.{ "/bin/sh", "-c", "true" },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
        .process_group = .new,
    });
    defer normal.deinit(testing.io);
    clock.publishChild(normal.status.pid);
    try testing.expect((try normal.wait(testing.io, .{ .duration = .{ .raw = .fromSeconds(2), .clock = .awake } })) != null);
    clock.finishChild();
    try testing.expectEqual(zxsh.eval.NativeChildState.idle, clock.child_state.load(.acquire));

    var prevented = zxsh.eval.TestClock.init(testing.io, null);
    zxsh.eval.native_interrupt_signal.store(@intCast(@intFromEnum(std.posix.SIG.TERM)), .release);
    try testing.expect(prevented.claimInterrupt() == .forward);
    try testing.expect(!prevented.beginChildLaunch());
    zxsh.eval.native_interrupt_signal.store(0, .release);

    try testing.expect(clock.beginChildLaunch());
    zxsh.eval.native_interrupt_signal.store(@intCast(@intFromEnum(std.posix.SIG.TERM)), .release);
    defer zxsh.eval.native_interrupt_signal.store(0, .release);
    try testing.expect(clock.claimInterrupt() == .wait);
    var child = try process.Child.spawn(testing.allocator, testing.io, .{
        .argv = &.{ "/bin/sh", "-c", "cat >/dev/null & wait" },
        .stdin = .pipe,
        .stdout = .ignore,
        .stderr = .ignore,
        .process_group = .new,
    });
    const group = child.status.pid;
    defer {
        _ = std.c.kill(-group, .KILL);
        child.deinit(testing.io);
    }
    clock.publishChild(group);
    const claim = clock.claimInterrupt();
    try testing.expect(claim == .kill_group);
    try testing.expectEqual(group, claim.kill_group);
    try testing.expectEqual(@as(c_int, 0), std.c.kill(-group, .KILL));
    try testing.expect((try child.wait(testing.io, .{ .duration = .{ .raw = .fromSeconds(2), .clock = .awake } })) != null);
    const until = std.Io.Clock.Timestamp.now(testing.io, .awake).addDuration(.{ .raw = .fromSeconds(2), .clock = .awake });
    while (std.Io.Clock.Timestamp.untilNow(until, testing.io).raw.nanoseconds < 0) {
        const rc = std.c.kill(-group, @enumFromInt(0));
        if (std.c.errno(rc) == .SRCH) return;
        try std.Thread.yield();
    }
    return error.TestChildGroupDidNotExit;
}

test "deadline during Result cleanup cannot be caught as data" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const source =
        \\proc scoped() -> Result[Unit] {
        \\  defer { while true { let local = 1 } }
        \\  return Ok()
        \\}
        \\test deadline { |ctx|
        \\  test.timeout(ctx, 30ms)
        \\  let result = scoped()
        \\  if let Err(failure) = result { print "caught timeout" }
        \\}
        \\
    ;
    const p = try prepared(arena, source);
    const index = for (p.functions, 0..) |function, i| {
        if (function.kind == .@"test") break i;
    } else return error.TestUnexpectedResult;
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    var clock = zxsh.eval.TestClock.init(testing.io, .fromSeconds(1));
    const outcome = try zxsh.eval.runTest(arena, .{
        .gpa = testing.allocator, .io = testing.io, .out = &out.writer, .err = &err.writer,
        .executable = "zxsht", .args = &.{}, .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
        .scripts = .{ .xsh_bin = "/bin/sh", .temp_root = root, .deadline = clock.deadline(), .clock = &clock },
    }, p, @intCast(index), "deadline");
    try testing.expect(outcome == .timed_out);
    try testing.expectEqualStrings("", out.written());
}

fn runScriptTestsRecording(arena: std.mem.Allocator, text: []const u8, root: []const u8, limit: std.Io.Duration, records: ?*std.ArrayList(zxsh.eval.InvocationRecord)) ![]zxsh.eval.TestOutcome {
    return runScriptTestsWithCandidate(arena, text, root, limit, records, "/bin/sh");
}

fn runScriptTestsWithCandidate(arena: std.mem.Allocator, text: []const u8, root: []const u8, limit: std.Io.Duration, records: ?*std.ArrayList(zxsh.eval.InvocationRecord), candidate: []const u8) ![]zxsh.eval.TestOutcome {
    const p = switch (try zxsh.prepare(arena, "t.xsh", text, .run)) {
        .program => |p| p,
        .rejected => return error.TestUnexpectedResult,
    };
    var outcomes: std.ArrayList(zxsh.eval.TestOutcome) = .empty;
    for (p.ir.functions, 0..) |f, index| {
        if (f.kind != .@"test") continue;
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        try outcomes.append(arena, try zxsh.eval.runTest(arena, .{
            .gpa = testing.allocator,
            .io = testing.io,
            .out = &out.writer,
            .err = &err.writer,
            .executable = "zxsht",
            .args = &.{},
            .env = &empty_env,
            .source = p.source,
            .scripts = .{
                .xsh_bin = candidate,
                .temp_root = root,
                .records = records,
                .deadline = (std.Io.Timeout{ .duration = .{ .raw = limit, .clock = .awake } }).toDeadline(testing.io),
            },
        }, p.ir, @intCast(index), f.name));
    }
    return outcomes.items;
}

test "nested unsupported diagnostics refuse the enclosing test" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test unsupported { |ctx|
        \\  let result = test.run_script(ctx, r"""printf 'err[zxsh.unsupported]: refused\n' >&2; exit 2""")?
        \\  assert ! result.success
        \\}
        \\test ordinary { |ctx|
        \\  let result = test.run_script(ctx, r"""printf 'err[check.type-mismatch]: wrong\n' >&2; exit 2""")?
        \\  assert ! result.success
        \\}
        \\test mixed { |ctx|
        \\  let result = test.run_script(ctx, r"""printf 'err[zxsh.unsupported]: refused\nerr[check.type-mismatch]: wrong\n' >&2; exit 2""")?
        \\  assert ! result.success
        \\}
        \\test mixed_runtime { |ctx|
        \\  let result = test.run_script(ctx, r"""printf 'err[zxsh.unsupported]: refused\nerr: runtime failure\n' >&2; exit 2""")?
        \\  assert ! result.success
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expectEqual(@as(usize, 4), outcomes.len);
    try testing.expect(outcomes[0] == .failed);
    try testing.expect(outcomes[1] == .passed);
    try testing.expect(outcomes[2] == .passed);
    try testing.expect(outcomes[3] == .passed);
}

test "test temporary helpers name and create resources like xsh" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test temp_helpers { |ctx|
        \\  assert ctx.core_dir == fs.cwd()?
        \\  let a = test.temp_path(ctx)
        \\  let b = test.temp_path(ctx, name: "a/b:c")
        \\  let c = test.temp_dir(ctx, name: "dir")?
        \\  let d = test.temp_file(ctx, name: "file", contents: b"hello")?
        \\  assert a.name() == "tmp-1"
        \\  assert b.name() == "a_b_c-2"
        \\  assert c.name() == "dir-3"
        \\  assert d.name() == "file-4"
        \\  assert d.read_text()? == "hello"
        \\  let raw = test.temp_file(ctx, contents: b"\xff\0")?
        \\  assert raw.read_bytes()? == b"\xff\0"
        \\  let original = ["a"]
        \\  assert original.extend(["b", "c"]) == ["a", "b", "c"]
        \\  assert original == ["a"]
        \\}
        \\test temp_defaults { |ctx|
        \\  let a = test.temp_dir(ctx)?
        \\  let b = test.temp_file(ctx)?
        \\  let c = test.temp_path(ctx, "  ")
        \\  let d = test.temp_file(ctx, "positional", b"data")?
        \\  assert a.name() == "tmp-1"
        \\  assert b.name() == "tmp-2"
        \\  assert b.read_text()? == ""
        \\  assert c.name() == "tmp-3"
        \\  assert d.name() == "positional-4"
        \\  assert d.read_text()? == "data"
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expectEqual(@as(usize, 2), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
    try testing.expect(outcomes[1] == .passed);
}

test "a command plan option prepares an accepted process plan" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const source = "let plan = process.command_argv(p\"/bin/cat\", [\"cat\"], p\".\", {}, p\"input\", p\"out\", p\"err\", accept: [0])\n";
    const outcome = try zxsh.prepare(arena.allocator(), "plan.xsh", source, .run);
    switch (outcome) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    }
}

test "process plans preserve argv, environment, streams, and exit status" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").xsh_test_helper, arena);
    const outcomes = try runScriptTestsWithCandidate(arena,
        \\proc execute(ctx: TestContext, vars: Record) [fs, process, error] -> Result[Int] {
        \\  let dir = test.temp_dir(ctx)?
        \\  let out = fp"{dir}/out"
        \\  let err = fp"{dir}/err"
        \\  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "printf '%s' \"$FLAG\"; cat; printf err >&2; exit 7"], dir, vars, b"input", out, err)
        \\  let status = process.run(plan)?
        \\  assert out.read_bytes()? == b"valueinput"
        \\  assert err.read_text()? == "err"
        \\  Ok(status.exit_code()?)
        \\}
        \\test command { |ctx|
        \\  assert execute(ctx, {FLAG: "value"})? == 7
        \\  let dir = test.temp_dir(ctx)?
        \\  let argv0_out = fp"{dir}/argv0-out"
        \\  let argv0_err = fp"{dir}/argv0-err"
        \\  let probe_plan = process.command_argv(ctx.xsh_bin, ["chosen", "show-argv0"], dir, {}, b"", argv0_out, argv0_err)
        \\  assert process.run(probe_plan)?.exit_code()? == 0
        \\  assert argv0_out.read_text()? == "63686f73656e\n"
        \\}
        \\test missing { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let plan = process.command_argv(p"/does-not-exist", ["x"], dir, {}, b"", fp"{dir}/out", fp"{dir}/err")
        \\  let status = process.run(plan)?
        \\  if let Ok(_) = status.exit_code() { assert false }
        \\}
        \\test raw_argv { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let out = fp"{dir}/out"
        \\  let err = fp"{dir}/err"
        \\  let word = b"x\xff" as Path
        \\  let plan = process.command_argv(p"/bin/sh", [p"sh", p"-c", p"printf %s \"$1\"", p"zero", word], dir, {}, b"", out, err)
        \\  assert process.run(plan)?.exit_code()? == 0
        \\  assert out.read_bytes()? == b"x\xff"
        \\}
        \\test redirection_failure { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "exit 0"], dir, {}, b"", p"/does-not-exist/out", fp"{dir}/err")
        \\  if let Err(failure) = process.run(plan) { assert failure.message == "No such file or directory (os error 2)" } else { assert false }
        \\}
        \\test shared_output { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let out = fp"{dir}/out"
        \\  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "printf a; printf b >&2; printf c"], dir, {}, b"", out, out)
        \\  let status = process.run(plan)?
        \\  assert status.exit_code()? == 0
        \\  assert out.read_bytes()? == b"abc"
        \\}
        \\test path_environment { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let out = fp"{dir}/out"
        \\  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "printf %s \"$FLAG\""], dir, {FLAG: [p"/a", p"/b"]}, b"", out, fp"{dir}/err")
        \\  let status = process.run(plan)?
        \\  assert status.exit_code()? == 0
        \\  assert out.read_bytes()? == b"/a:/b"
        \\}
        \\test missing_cwd { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "exit 0"], p"/does-not-exist", {}, b"", fp"{dir}/out", fp"{dir}/err")
        \\  let status = process.run(plan)?
        \\  if let Err(failure) = status.exit_code() { assert failure.message == "status was not an exit" } else { assert false }
        \\}
        \\test signaled { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "kill -s TERM $$"], dir, {}, b"", fp"{dir}/out", fp"{dir}/err")
        \\  let status = process.run(plan)?
        \\  if let Ok(_) = status.exit_code() { assert false }
        \\}
        \\
    , root, .fromSeconds(60), null, candidate);
    try testing.expectEqual(@as(usize, 8), outcomes.len);
    for (outcomes) |outcome| try testing.expect(outcome == .passed);
}

test "result causes and contexts preserve values and evaluation order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\error Problem = Rejected(message: Str)
        \\var events: List[Str] = []
        \\proc payload() -> Problem { events += ["payload"]; Problem.Rejected(message: "outer") }
        \\proc origin() -> Error { events += ["cause"]; error.failure("inner") }
        \\proc kind() -> Str { events += ["kind"]; "stage" }
        \\proc detail() -> Str { events += ["detail"]; "detail" }
        \\pure make(cause: Str, label: Str) -> Result[Int, Error] {
        \\  Err(Problem.Rejected(message: "outer"), cause: error.failure(cause)).context(label, "detail")
        \\}
        \\proc forwarding() [error] -> Result[Int, Error] { Ok(make("inner", "stage")?) }
        \\proc reject(value: Int) -> Result[Unit, Problem] {
        \\  Err(Problem.Rejected(message: f"rejected {value}"), cause: error.failure("inner")).context("stage", "detail")
        \\}
        \\proc consume() -> Result[Unit] { [1] |> each(reject) }
        \\test cause_and_context {
        \\  let original: Result[Int, Error] = Err(Problem.Rejected(message: "outer"), cause: error.failure("inner"))
        \\  let alias = original
        \\  let decorated = original.context("stage", "detail")
        \\  assert alias == original
        \\  assert decorated != original
        \\  assert decorated == make("inner", "stage")
        \\  assert decorated == forwarding()
        \\  let recovered: Result[Int, Error] = try { make("inner", "stage")? }
        \\  assert decorated == recovered
        \\  assert decorated != make("different", "stage")
        \\  assert decorated != make("inner", "different")
        \\  if let Err(failure) = decorated { assert failure.message == "outer (stage: detail)" } else { assert false }
        \\  if let Err(failure) = original { assert failure.message == "outer" } else { assert false }
        \\  let success: Result[Int] = Ok(7).context("stage")
        \\  assert success == Ok(7)
        \\  let chained: Result[Int, Error] = Err(error.failure("outer")).context("first").context("second", "details")
        \\  if let Err(failure) = chained { assert failure.message == "outer (first) (second: details)" } else { assert false }
        \\  let ordered: Result[Int, Error] = Err(cause: origin(), payload()).context(message: detail(), kind: kind())
        \\  assert events == ["cause", "payload", "detail", "kind"]
        \\  assert ordered == decorated
        \\}
        \\test observer_context {
        \\  if let Err(failure) = consume() { assert failure.message == "rejected 1 (stage: detail)" } else { assert false }
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expectEqual(@as(usize, 2), outcomes.len);
    for (outcomes) |outcome| try testing.expect(outcome == .passed);
}

test "contextual failure diagnostics show the cause and context" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\error Problem = Rejected(message: Str)
        \\pure fail() -> Result[Int, Error] { Err(Problem.Rejected(message: "outer"), cause: error.failure("inner")).context("stage", "detail") }
        \\proc main() [error] { let _ = fail()? }
        \\
    ;
    const program = switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => |value| value,
        .rejected => return error.TestUnexpectedResult,
    };
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, program.ir));
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = program.source,
    }, program.ir);
    try testing.expectEqual(@as(u8, 3), status);
    try testing.expect(std.mem.indexOf(u8, err.written(), "err: Problem.Rejected: \"outer (stage: detail)\" context \"stage\": \"detail\"") != null);
    try testing.expect(std.mem.indexOf(u8, err.written(), "caused by: Error.validation: \"inner\"") != null);
}

test "context-only failures render plainly and caught untyped failures propagate at their new site" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const typed = try runCounted(state.allocator(),
        \\error Problem = Bad(message: Str)
        \\proc fail() -> Result[Unit, Problem] { Err(Problem.Bad(message: "bad")) }
        \\let caught = try { fail()? }
        \\let decorated = caught.context("stage")
        \\decorated?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), typed.status);
    try testing.expect(std.mem.startsWith(u8, typed.stderr, "err: Problem.Bad: bad (stage)\n"));
    try testing.expect(std.mem.indexOf(u8, typed.stderr, "context \"stage\"") == null);
    try testing.expect(std.mem.indexOf(u8, typed.stderr, "at t.xsh:5:1-5:11\n") != null);
    const untyped = try runCounted(state.allocator(),
        \\proc fail() [error] -> Result[Unit] { fail "bad" }
        \\let caught = try { fail()? }
        \\let decorated = caught.context("stage")
        \\decorated?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), untyped.status);
    try testing.expect(std.mem.startsWith(u8, untyped.stderr, "err: validation: bad (stage)\n"));
    try testing.expect(std.mem.indexOf(u8, untyped.stderr, "context \"stage\"") == null);
    try testing.expect(std.mem.indexOf(u8, untyped.stderr, "at t.xsh:4:1-4:11\n") != null);
}

test "Bytes.split preserves empty fields and splits an empty separator by raw byte" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\assert b"::a::::b::".split(b"::") == [b"", b"a", b"", b"b", b""]
        \\assert b"".split(b"x") == [b""]
        \\assert b"".split(b"").len() == 0
        \\assert b"\xc3\xa9".split(b"") == [b"\xc3", b"\xa9"]
        \\let pieces = bytes.from_text("a:b").split(b":")
        \\assert pieces == [b"a", b"b"]
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "time.format_ms preserves negative fractions and dates outside the nanosecond range" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\assert time.format_ms(-1, "%Y-%m-%d %H:%M:%S.%N %s", utc: true)? == "1969-12-31 23:59:59.999000000 -1"
        \\assert time.format_ms(16725225600000, "%Y-%m-%d", utc: true)? == "2500-01-01"
        \\assert time.format_ms(0, "%999999999999999999999Y", utc: true) is Err(_)
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "time.to_calendar_ms preserves negative fractions and dates outside the nanosecond range" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let before = time.to_calendar_ms(-1, utc: true)?
        \\assert before.year == 1969 and before.month == 12 and before.day == 31
        \\assert before.hour == 23 and before.minute == 59 and before.second == 59
        \\assert before.nanosecond == 999000000 and before.offset_seconds == 0
        \\let future = time.to_calendar_ms(16725225600000, utc: true)?
        \\assert future.year == 2500 and future.month == 1 and future.day == 1
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "crypto.ed25519_verify checks RFC 8032 vectors and malformed inputs" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\const public_key = b"\xd7\x5a\x98\x01\x82\xb1\x0a\xb7\xd5\x4b\xfe\xd3\xc9\x64\x07\x3a\x0e\xe1\x72\xf3\xda\xa6\x23\x25\xaf\x02\x1a\x68\xf7\x07\x51\x1a"
        \\const signature = b"\xe5\x56\x43\x00\xc3\x60\xac\x72\x90\x86\xe2\xcc\x80\x6e\x82\x8a\x84\x87\x7f\x1e\xb8\xe5\xd9\x74\xd8\x73\xe0\x65\x22\x49\x01\x55\x5f\xb8\x82\x15\x90\xa3\x3b\xac\xc6\x1e\x39\x70\x1c\xf9\xb4\x6b\xd2\x5b\xf5\xf0\x59\x5b\xbe\x24\x65\x51\x41\x43\x8e\x7a\x10\x0b"
        \\assert crypto.ed25519_verify(message: b"", public_key: public_key, signature: signature)?
        \\assert !crypto.ed25519_verify(b"\x00", public_key, signature)?
        \\test.error_kind(crypto.ed25519_verify(b"", public_key[0..31], signature), "crypto-ed25519-public-key-length")
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "try preserves native read errno across procedure calls and leaves decoding errors unnumbered" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc read_missing(path: Path) [fs, error] -> Bytes {
        \\  path.read_bytes()?
        \\}
        \\let root = fs.tempdir()?
        \\let root_path = root.host_path()?
        \\let path = fp"{root_path}/missing"
        \\if let Err(failure) = try { path.read_text()? } {
        \\  assert (failure.errno ?? -1) == 2
        \\} else { assert false }
        \\if let Err(failure) = try { read_missing(path) } {
        \\  assert (failure.errno ?? -1) == 2
        \\} else { assert false }
        \\path.write(b"\xff")?
        \\if let Err(failure) = try { path.read_text()? } {
        \\  assert failure.errno == null
        \\} else { assert false }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux musl path and descriptor metadata omit creation time" {
    if (@import("builtin").os.tag != .linux or !@import("builtin").abi.isMusl()) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let root = fs.tempdir()?
        \\let root_path = root.host_path()?
        \\let host_path = fp"{root_path}/data"
        \\host_path.write("abc")?
        \\let fd = unix.open_fd(host_path, nonblock: false)?
        \\let named = fs.stat(host_path)?
        \\let opened = unix.fd_stat(fd)?
        \\unix.close_fd(fd)
        \\assert named.birth_ns == null
        \\assert opened.birth_ns == null
        \\assert named.mtime_ns == opened.mtime_ns
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "unix.fd_stat reads descriptor metadata and reports a closed descriptor" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let root = fs.tempdir()?
        \\let root_path = root.host_path()?
        \\let host_path = fp"{root_path}/data"
        \\host_path.write("abcdefg", mode: 0o644)?
        \\let fd = unix.open_fd(host_path, nonblock: false)?
        \\assert unix.fd_stat(fd)?.size == 7
        \\host_path.write("ab", mode: 0o644)?
        \\assert unix.fd_stat(fd)?.size == 2
        \\unix.close_fd(fd)
        \\if let Err(failure) = unix.fd_stat(fd) {
        \\  assert (failure.errno ?? -1) == 9
        \\} else { assert false }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "unix.read_utmp decodes complete native records and ignores a partial tail" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var raw: [385]u8 = @splat(0);
    const endian = @import("builtin").cpu.arch.endian();
    std.mem.writeInt(i16, raw[0..2], 7, endian);
    std.mem.writeInt(i32, raw[4..8], 42, endian);
    @memcpy(raw[44..47], "a\xffb");
    raw[348..352].* = .{ 192, 0, 2, 1 };
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "utmp", .data = &raw });
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ root, "utmp" });
    const ran = try runCounted(arena,
        \\let rows: List[UnixUtmp] = unix.read_utmp(env.get("UTMP")? as Path)?
        \\assert rows.len() == 1
        \\assert rows[0].kind == "user_process"
        \\assert rows[0].pid == 42
        \\assert rows[0].user == "a�b"
        \\assert rows[0].addr == "192.0.2.1"
        \\assert unix.read_utmp((env.get("UTMP")? + ".missing") as Path) is Err(is NotFound)
    , &.{.{ "UTMP", path }});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "bytes utf8 returns a checked result" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\pure decode(raw: Bytes) -> Result[Str] { Ok(raw.utf8()?) }
        \\test decoding {
        \\  let good = b"hello".utf8() ?? "bad"
        \\  let bad = b"\xff".utf8() ?? "bad"
        \\  assert good == "hello"
        \\  assert bad == "bad"
        \\  assert decode(b"ok")? == "ok"
        \\  assert (decode(b"\xff") ?? "bad") == "bad"
        \\  if let Ok(text) = b"ok".utf8() { assert text == "ok" } else { assert false }
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expectEqual(@as(usize, 1), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
}

test "test temporary helper named arguments report xsh diagnostics" {
    const cases = [_]struct { text: []const u8, code: []const u8, message: []const u8 }{
        .{ .text = "test bad { |ctx| let p = test.temp_path(ctx, wrong: \"x\") }\n", .code = "check.named-arg", .message = "unknown named parameter `wrong`" },
        .{ .text = "test bad { |ctx| let p = test.temp_path(ctx, name: 42) }\n", .code = "check.type-mismatch", .message = "type mismatch" },
        .{ .text = "test bad { |ctx| let p = test.temp_file(ctx, contents: 42)? }\n", .code = "check.type-mismatch", .message = "type mismatch" },
    };
    for (cases) |case| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", case.text, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                try testing.expectEqualStrings(case.code, r.diagnostics[0].code);
                try testing.expectEqualStrings(case.message, r.diagnostics[0].message);
            },
        }
    }
}

test "test expect supplies environment and stdin to the child" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test env_and_stdin { |ctx|
        \\  let r = test.expect(ctx, r"""printf '%s\n' "$BPOZ_VALUE"; cat; printf '\n'""", status: 0, env: {BPOZ_VALUE: "hello"}, stdin: b"world")?
        \\  assert r.stdout == "hello\nworld\n"
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expectEqual(@as(usize, 1), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
}

test "test script helpers bind named and positional arguments" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\proc inferred_context(ctx) {
        \\  let dir = test.temp_dir(ctx)?
        \\  assert dir.name() == "tmp-1"
        \\}
        \\proc inferred_script_context(ctx) {
        \\  let result = test.run_xsh(ctx: ctx, source: "printf ok")?
        \\  assert result.stdout == "ok"
        \\}
        \\test named_script_args { |ctx|
        \\  inferred_context(ctx)
        \\  inferred_script_context(ctx)
        \\  let a = test.run_script(ctx, r"""printf '%s %s\n' "$1" "$2"; :""", args: ["one"])?
        \\  let b = test.run_xsh(ctx, r"""printf '%s %s\n' "$1" "$2"; :""", xsh_args: [], script_args: ["two"])?
        \\  assert a.stdout == "-- one\n"
        \\  assert b.stdout == "-- two\n"
        \\}
        \\test positional_expect { |ctx|
        \\  let output = test.expect(ctx, r"printf '7\n'", 0, [], ["7"])?
        \\  assert output.stdout == "7\n"
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expectEqual(@as(usize, 2), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
    try testing.expect(outcomes[1] == .passed);
}

test "test script helper forwards xsh options on retained results" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const outcomes = try runScriptTestsWithCandidate(arena,
        \\test startup { |ctx|
        \\  let r = test.run_xsh(ctx, "print unexpected", xsh_args: ["--startup"])
        \\  let output = r?
        \\  assert output.status == 0
        \\  assert output.stdout == ""
        \\}
    , root, .fromSeconds(60), null, candidate);
    try testing.expectEqual(@as(usize, 1), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
}

test "test script argv preserves Path bytes and text order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const text =
        \\test t_paths { |ctx|
        \\  let cmd = "printf '%s|%s|%s' \"$1\" \"$2\" \"$3\""
        \\  let paths = [p"one path", p"two"]
        \\  let expected = test.expect(ctx, cmd, status: 0, args: paths)?
        \\  assert expected.stdout == "--|one path|two"
        \\  let mixed = test.run_script(ctx, cmd, [p"mixed path", "ordinary text"])?
        \\  assert mixed.stdout == "--|mixed path|ordinary text"
        \\  let words: List[Union[Path, Str]] = [p"last path", "last text"]
        \\  let reversed = test.run_script(ctx, cmd, args: words)?
        \\  assert reversed.stdout == "--|last path|last text"
        \\}
        \\
    ;
    const outcomes = try runScriptTests(arena, text, root, .fromSeconds(60));
    try testing.expectEqualSlices(zxsh.eval.TestOutcome, &.{.passed}, outcomes);
}

test "test script helpers report invalid named arguments" {
    const cases = [_]struct { text: []const u8, code: []const u8, message: []const u8, label: []const u8 }{
        .{ .text = "test t { |ctx| test.expect(ctx, \"\", status: 0, stdin: \"x\")? }\n", .code = "check.type-mismatch", .message = "type mismatch", .label = "expected Bytes, found Str" },
        .{ .text = "test t { |ctx| test.expect(ctx, \"\", status: 0, env: 1)? }\n", .code = "check.type-mismatch", .message = "type mismatch", .label = "expected Record, found Int" },
        .{ .text = "test t { |ctx| test.run_script(ctx, \"\", bogus: 1)? }\n", .code = "check.named-arg", .message = "unknown named parameter `bogus`", .label = "unknown named parameter `bogus`" },
        .{ .text = "test t { |ctx| let r = test.run_xsh(ctx, \"\", xsh_args: 1)? }\n", .code = "check.type-mismatch", .message = "type mismatch", .label = "expected List[Str], found Int" },
    };
    for (cases) |case| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", case.text, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                try testing.expectEqualStrings(case.code, r.diagnostics[0].code);
                try testing.expectEqualStrings(case.message, r.diagnostics[0].message);
                try testing.expectEqualStrings(case.label, r.diagnostics[0].label);
            },
        }
    }
}

test "test script environment fields report Rust runtime type errors" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const p = switch (try zxsh.prepare(arena, "t.xsh", "test invalid_env { |ctx| test.expect(ctx, \"\", status: 0, env: {BAD: 42})? }\n", .run)) {
        .program => |program| program,
        .rejected => return error.TestUnexpectedResult,
    };
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const outcome = try zxsh.eval.runTest(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsht",
        .args = &.{},
        .env = &empty_env,
        .source = p.source,
        .scripts = .{ .xsh_bin = "/bin/sh", .temp_root = root, .deadline = .none },
    }, p.ir, 1, "invalid_env");
    try testing.expect(outcome == .failed);
    try testing.expect(std.mem.indexOf(u8, err.written(), "err[runtime.error]: test.expect env field `BAD` expected Str or Path, found Int\n") != null);
    try testing.expect(std.mem.indexOf(u8, err.written(), "err: type-error: test.expect env field `BAD` expected Str or Path, found Int\n") != null);
}

test "verifier rejects malformed test helper instructions" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena,
        \\test t { |ctx|
        \\  let file_path = test.temp_path(ctx, name: "x")
        \\  let wrong_argv = [1]
        \\  let result = test.expect(ctx, "", status: 0, stdin: b"")?
        \\}
        \\
    );
    var m = try Mutable.init(arena, p);
    const temp = m.find(1, .test_temp);
    m.code[temp].c = 3;
    try expectRejected(arena, m.program(), "bad test temporary operation");
    m.code[temp].c = 0;
    const script = m.find(1, .test_script_io);
    const operands = m.code[script].b + 1;
    const status = m.extra[operands + 2];
    m.extra[operands + 2] = ir.none;
    try expectRejected(arena, m.program(), "test expectation lacks status");
    m.extra[operands + 2] = status;
    const wrong_argv = m.find(1, .list_new);
    m.extra[operands + 5] = m.code[wrong_argv].a;
    try expectRejected(arena, m.program(), "test script argv has invalid item type");
}

test "invocation records survive a test removing its temporary root" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(testing.io, "root", .default_dir);
    const root = try tmp.dir.realPathFileAlloc(testing.io, "root", arena);
    try tmp.dir.deleteDir(testing.io, "root");
    try zxsh.eval.writeInvocationRecords(arena, testing.io, root, &.{});
    const data = try tmp.dir.readFileAlloc(testing.io, "root/zxsh-invocations.json", arena, .limited(4096));
    try testing.expectEqualStrings("[]", data);
}

test "nested invocation recording is optional and preserves arguments and stderr bytes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const text =
        \\test t_record { |ctx|
        \\  env.PATH.prepend("/recorded-path")?
        \\  let r = test.expect(ctx, "printf '\\377%s' \"$2\" >&2; exit 2", status: 2, args: ["hello world"], env: {CUSTOM_TEST_VAR: "test value"})?
        \\  assert r.status == 2
        \\}
        \\
    ;
    const off = try runScriptTests(arena, text, root, .fromSeconds(60));
    try testing.expect(off[0] == .passed);
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "zxsh-invocations.json", .{}));
    var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
    const on = try runScriptTestsRecording(arena, text, root, .fromSeconds(60), &records);
    try testing.expect(on[0] == .passed);
    try testing.expectEqual(@as(usize, 1), records.items.len);
    try testing.expectEqualStrings("--", records.items[0].argv[0]);
    try testing.expectEqualStrings("hello world", records.items[0].argv[1]);
    try testing.expect(records.items[0].inherited_environment_changed);
    try testing.expectEqual(@as(usize, 1), records.items[0].environment.len);
    try testing.expectEqualStrings("CUSTOM_TEST_VAR", records.items[0].environment[0].name);
    try testing.expectEqualStrings("test value", records.items[0].environment[0].value);
    try testing.expectEqualStrings("ff68656c6c6f20776f726c64", records.items[0].stderr_hex);
    try testing.expectEqual(@as(i64, 2), records.items[0].status);
    try zxsh.eval.writeInvocationRecords(arena, testing.io, root, records.items);
    const data = try tmp.dir.readFileAlloc(testing.io, "zxsh-invocations.json", arena, .limited(4096));
    const decoded = try std.json.parseFromSlice([]zxsh.eval.InvocationRecord, arena, data, .{});
    try testing.expectEqualStrings("hello world", decoded.value[0].argv[1]);
    try testing.expectEqualStrings("CUSTOM_TEST_VAR", decoded.value[0].environment[0].name);
    try testing.expectEqualStrings("test value", decoded.value[0].environment[0].value);
    try testing.expectEqualStrings("ff68656c6c6f20776f726c64", decoded.value[0].stderr_hex);
    try testing.expectEqual(@as(i64, 2), decoded.value[0].status);

}

test "process candidate observation distinguishes preparation refusal from exit status and output" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const source =
        \\test rejected { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let source = test.temp_file(ctx, contents: b"proc publish(dest: Path) { let rows = run.stream @args }\n")?
        \\  let out = fp"{dir}/out"
        \\  let err = fp"{dir}/err"
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, source], dir, {}, b"", out, err))?
        \\  assert status.exit_code()? == 2
        \\  assert out.read_bytes()? == b""
        \\  assert "err[zxsh.unsupported]" in err.read_text()?
        \\}
        \\test shared_redirect { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let source = test.temp_file(ctx, contents: b"proc publish(dest: Path) { let rows = run.stream @args }\n")?
        \\  let out = fp"{dir}/combined"
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, source], dir, {}, b"", out, out))?
        \\  assert status.exit_code()? == 2
        \\  assert "err[zxsh.unsupported]" in out.read_text()?
        \\}
        \\test status_two { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let source = test.temp_file(ctx, contents: b"exit 2\n")?
        \\  let out = fp"{dir}/out"
        \\  let err = fp"{dir}/err"
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, source], dir, {}, b"", out, err))?
        \\  assert status.exit_code()? == 2
        \\  assert out.read_bytes()? == b""
        \\  assert err.read_bytes()? == b""
        \\}
        \\test fake_stderr { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let source = test.temp_file(ctx, contents: b"eprint \"err[zxsh.unsupported]: fake\"\nexit 2\n")?
        \\  let out = fp"{dir}/out"
        \\  let err = fp"{dir}/err"
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, source], dir, {}, b"", out, err))?
        \\  assert status.exit_code()? == 2
        \\  assert out.read_bytes()? == b""
        \\  assert err.read_text()? == "err[zxsh.unsupported]: fake\n"
        \\}
        \\test fake_after_output { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let source = test.temp_file(ctx, contents: b"print \"before\"\neprint \"err[zxsh.unsupported]: fake\"\nexit 2\n")?
        \\  let out = fp"{dir}/out"
        \\  let err = fp"{dir}/err"
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, source], dir, {}, b"", out, err))?
        \\  assert status.exit_code()? == 2
        \\  assert out.read_text()? == "before\n"
        \\  assert err.read_text()? == "err[zxsh.unsupported]: fake\n"
        \\}
        \\test runtime_refusal_after_output { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let source = test.temp_file(ctx, contents: b"print \"before\"\np\"helper.xsh\".write(\"proc publish(dest: Path) { let rows = run.stream @args }\\n\")\nlet loaded = module.load(p\"helper.xsh\")?\n")?
        \\  let out = fp"{dir}/out"
        \\  let err = fp"{dir}/err"
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, source], dir, {}, b"", out, err))?
        \\  assert status.exit_code()? == 2
        \\  assert out.read_text()? == "before\n"
        \\  assert "err[zxsh.unsupported]" in err.read_text()?
        \\}
        \\test other_executable { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let out = fp"{dir}/out"
        \\  let err = fp"{dir}/err"
        \\  let status = process.run(process.command_argv(p"/bin/sh", ["sh", "-c", "printf 'err[zxsh.unsupported]: fake\\n' >&2; exit 2"], dir, {}, b"", out, err))?
        \\  assert status.exit_code()? == 2
        \\  assert out.read_bytes()? == b""
        \\  assert err.read_text()? == "err[zxsh.unsupported]: fake\n"
        \\}
        \\test environment { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let source = test.temp_file(ctx, contents: b"print ${env.get(\"ZXSH_TEST_PREPARATION_OBSERVATION\")?}\n")?
        \\  let out = fp"{dir}/out"
        \\  let err = fp"{dir}/err"
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, source], dir, {ZXSH_TEST_PREPARATION_OBSERVATION: "kept"}, b"", out, err))?
        \\  assert status.exit_code()? == 0
        \\  assert out.read_text()? == "kept\n"
        \\}
        \\test replacement { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let launcher = fp"{dir}/launcher.xsh"
        \\  let leaf = fp"{dir}/leaf.xsh"
        \\  launcher.write(r"""
        \\let shell = applet.current_exe()?
        \\let environment: Map[Str, Bytes] = {ZXSH_TEST_PREPARATION_OBSERVATION: b"replacement"}
        \\unix.exec_env(process.command_argv(shell, [shell, p"leaf.xsh"]), environment)
        \\""")
        \\  leaf.write("let report = rx\"(?i)a{100001}\"\n")
        \\  let quiet = process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, launcher], dir, {}, b"", p"/dev/null", p"/dev/null")
        \\  assert process.run(quiet)?.exit_code()? == 2
        \\  leaf.write(r"""
        \\print ${env.get("ZXSH_TEST_PREPARATION_OBSERVATION")?}
        \\exit 2
        \\""")
        \\  let out = fp"{dir}/out"
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin, launcher], dir, {}, b"", out))?
        \\  assert status.exit_code()? == 2
        \\  assert out.read_text()? == "replacement\n"
        \\}
        \\
    ;
    var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
    const outcomes = try runScriptTestsWithCandidate(arena, source, root, .fromSeconds(60), &records, candidate);
    try testing.expectEqual(@as(usize, 9), outcomes.len);
    for (outcomes) |outcome| try testing.expect(outcome == .passed);
    try testing.expectEqual(@as(usize, 3), records.items.len);
    try testing.expect(records.items[0].preparation_refused);
    try testing.expect(records.items[1].preparation_refused);
    try testing.expect(records.items[2].preparation_refused);
    try testing.expectEqual(@as(i64, 2), records.items[0].status);
}

test "failed child status assertion records only an unsupported preparation" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const source =
        \\test child_status { |ctx|
        \\  let root = ctx.temp_root
        \\  let script = fp"{root}/child.xsh"
        \\  let out = fp"{root}/out"
        \\  let err = fp"{root}/err"
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, [ctx.xsh_bin.display(), script.display(), "--"], root, {LC_ALL: "C"}, b"abc", out, err))?
        \\  assert status.exit_code()? == 0
        \\}
    ;
    for ([_]struct { child: []const u8, refused: bool }{
        .{ .child = "exit 2\n", .refused = false },
        .{ .child = "let n: Int = \"bad\"\n", .refused = false },
        .{ .child = "let n: Int = \"bad\"\nlet name = system.uname()\n", .refused = false },
        .{ .child = "let n: Int = \"bad\"\nlet report = rx\"(?i)a{100001}\"\n", .refused = true },
    }) |case| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = case.child });
        var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
        const outcomes = try runScriptTestsWithCandidate(arena, source, root, .fromSeconds(60), &records, candidate);
        try testing.expectEqual(@as(usize, 1), outcomes.len);
        try testing.expect(outcomes[0] == .failed);
        if (case.refused) {
            try testing.expectEqual(@as(usize, 1), records.items.len);
            try testing.expect(records.items[0].preparation_refused);
        } else try testing.expectEqual(@as(usize, 0), records.items.len);
    }
}

test "a zxsh refusal reaches the test through a shell that process.run starts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const source =
        \\test through_shell { |ctx|
        \\  let words = [p"sh", p"-c", p"exec \"$@\"", p"sh", ctx.xsh_bin, fp"{ctx.temp_root}/child.xsh"]
        \\  let status = process.run(process.command_argv(p"/bin/sh", words, ctx.temp_root, {}, b"", p"/dev/null", p"/dev/null"))?
        \\  assert status.exited_with(0)
        \\}
    ;
    for ([_]struct { child: []const u8, refused: bool }{
        .{ .child = "exit 2\n", .refused = false },
        .{ .child = "let report = rx\"(?i)a{100001}\"\n", .refused = true },
    }) |case| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = case.child });
        var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
        const outcomes = try runScriptTestsWithCandidate(arena, source, root, .fromSeconds(60), &records, candidate);
        try testing.expectEqualSlices(zxsh.eval.TestOutcome, &.{.failed}, outcomes);
        try testing.expectEqual(@as(usize, if (case.refused) 1 else 0), records.items.len);
        for (records.items) |record| try testing.expect(record.preparation_refused);
    }
}

test "spawned zxsh refusal is recorded whether or not the test waits for it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const source =
        \\test waited { |ctx|
        \\  let child = spawn process.command_argv(ctx.xsh_bin, [ctx.xsh_bin.display(), fp"{ctx.temp_root}/child.xsh".display()], ctx.temp_root, {}, b"", p"/dev/null", p"/dev/null")?
        \\  assert (wait child?).exited_with(2)
        \\}
        \\test abandoned { |ctx|
        \\  let child = spawn process.command_argv(ctx.xsh_bin, [ctx.xsh_bin.display(), fp"{ctx.temp_root}/child.xsh".display()], ctx.temp_root, {}, b"", p"/dev/null", p"/dev/null")?
        \\  time.sleep(500ms)
        \\  assert false
        \\}
    ;
    for ([_]struct { child: []const u8, refused: bool }{
        .{ .child = "exit 2\n", .refused = false },
        .{ .child = "let report = rx\"(?i)a{100001}\"\n", .refused = true },
    }) |case| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = case.child });
        var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
        const outcomes = try runScriptTestsWithCandidate(arena, source, root, .fromSeconds(60), &records, candidate);
        try testing.expectEqualSlices(zxsh.eval.TestOutcome, &.{ .passed, .failed }, outcomes);
        try testing.expectEqual(@as(usize, if (case.refused) 2 else 0), records.items.len);
        for (records.items) |record| try testing.expect(record.preparation_refused);
    }
}

test "replacement zxsh reports preparation refusal without exposing its observation environment" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "launcher.xsh", .data =
        \\proc main(...args: List[Bytes]) {
        \\  let executable = applet.current_exe()?
        \\  let plan = process.command_argv(executable, [executable, args[0] as Path])
        \\  let environment: Map[Str, Bytes] = {ZXSH_TEST_PREPARATION_OBSERVATION: b"replacement"}
        \\  unix.exec_env(plan, environment)
        \\}
        \\
    });
    const source =
        \\test through_launcher { |ctx|
        \\  let root = ctx.temp_root
        \\  let out = fp"{root}/out"
        \\  let err = fp"{root}/err"
        \\  let words = [ctx.xsh_bin, fp"{root}/launcher.xsh", fp"{root}/replacement.xsh"]
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, words, root, {ZXSH_TEST_PREPARATION_OBSERVATION: "before exec"}, b"", out, err))?
        \\  assert status.exit_code()? == 2
        \\}
        \\
    ;
    for ([_]struct { child: []const u8, refused: bool }{
        .{ .child = "print ${env.get(\"ZXSH_TEST_PREPARATION_OBSERVATION\")?}\nexit 2\n", .refused = false },
        .{ .child = "cd (p\".\") {}\nprint ${env.get(\"ZXSH_TEST_PREPARATION_OBSERVATION\")?}\nexit 2\n", .refused = false },
        .{ .child = "let name = system.uname()\nprint ${env.get(\"ZXSH_TEST_PREPARATION_OBSERVATION\")?}\nexit 2\n", .refused = false },
        .{ .child = "let report = rx\"(?i)a{100001}\"\n", .refused = true },
        .{ .child = "proc publish(dest: Path) { let rows = run.stream @args }\n", .refused = true },
    }) |case| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "replacement.xsh", .data = case.child });
        var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
        const outcomes = try runScriptTestsWithCandidate(arena, source, root, .fromSeconds(60), &records, candidate);
        try testing.expectEqualSlices(zxsh.eval.TestOutcome, &.{.passed}, outcomes);
        try testing.expectEqualStrings(if (case.refused) "" else "replacement\n", try tmp.dir.readFileAlloc(testing.io, "out", arena, .limited(1024)));
        try testing.expectEqual(@as(usize, if (case.refused) 1 else 0), records.items.len);
        if (case.refused) try testing.expect(records.items[0].preparation_refused);
    }
}

test "a shell wrapper handed this zxsh keeps the observation of the script it starts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "launcher.xsh", .data =
        \\proc main(...args: List[Bytes]) {
        \\  let executable = applet.current_exe()?
        \\  let words = [p"/bin/sh", p"-c", p"umask 022 || exit; exec \"$@\"", p"wrap", executable, args[0] as Path]
        \\  let environment: Map[Str, Bytes] = {PATH: b"/usr/bin:/bin"}
        \\  unix.exec_env(process.command_argv(p"/bin/sh", words), environment)
        \\}
        \\
    });
    const source =
        \\test through_shell { |ctx|
        \\  let root = ctx.temp_root
        \\  let words = [ctx.xsh_bin, fp"{root}/launcher.xsh", fp"{root}/child.xsh"]
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, words, root, {}, b"", fp"{root}/out", fp"{root}/err"))?
        \\  assert status.exit_code()? == 2
        \\}
        \\
    ;
    for ([_]struct { child: []const u8, refused: bool }{
        .{ .child = "print ${env.get(\"ZXSH_TEST_PREPARATION_OBSERVATION\") ?? \"unset\"}\nexit 2\n", .refused = false },
        .{ .child = "let report = rx\"(?i)a{100001}\"\n", .refused = true },
    }) |case| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = case.child });
        var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
        const outcomes = try runScriptTestsWithCandidate(arena, source, root, .fromSeconds(60), &records, candidate);
        try testing.expectEqualSlices(zxsh.eval.TestOutcome, &.{.passed}, outcomes);
        try testing.expectEqualStrings(if (case.refused) "" else "unset\n", try tmp.dir.readFileAlloc(testing.io, "out", arena, .limited(1024)));
        try testing.expectEqual(@as(usize, if (case.refused) 1 else 0), records.items.len);
        if (case.refused) try testing.expect(records.items[0].preparation_refused);
    }
}

test "a zxsh relays its observation through a run or spawned shell to the zxsh that shell starts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const source =
        \\test through_shell_grandchild { |ctx|
        \\  let root = ctx.temp_root
        \\  let words = [ctx.xsh_bin, fp"{root}/outer.xsh", fp"{root}/child.xsh"]
        \\  let status = process.run(process.command_argv(ctx.xsh_bin, words, root, {}, b"", fp"{root}/out", fp"{root}/err"))?
        \\  assert status.exit_code()? == 0
        \\}
        \\
    ;
    const prefix =
        \\proc main(...args: List[Bytes]) {
        \\  let executable = applet.current_exe()?
        \\  let words = [p"/bin/sh", p"-c", p"exec \"$@\"", p"wrap", executable, args[0] as Path]
        \\
    ;
    for ([_][]const u8{
        "  let _ = process.run(process.command_argv(p\"/bin/sh\", words))?\n}\n",
        "  let child = spawn process.command_argv(p\"/bin/sh\", words)?\n  let _ = wait child?\n}\n",
    }) |launch| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "outer.xsh", .data = try std.mem.concat(arena, u8, &.{ prefix, launch }) });
        for ([_]struct { child: []const u8, refused: bool }{
            .{ .child = "print ${env.get(\"ZXSH_TEST_PREPARATION_OBSERVATION\") ?? \"unset\"}\nexit 2\n", .refused = false },
            .{ .child = "let report = rx\"(?i)a{100001}\"\n", .refused = true },
        }) |case| {
            try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = case.child });
            var records: std.ArrayList(zxsh.eval.InvocationRecord) = .empty;
            const outcomes = try runScriptTestsWithCandidate(arena, source, root, .fromSeconds(60), &records, candidate);
            try testing.expectEqualSlices(zxsh.eval.TestOutcome, &.{.passed}, outcomes);
            try testing.expectEqualStrings(if (case.refused) "" else "unset\n", try tmp.dir.readFileAlloc(testing.io, "out", arena, .limited(1024)));
            try testing.expectEqual(@as(usize, if (case.refused) 1 else 0), records.items.len);
            if (case.refused) try testing.expect(records.items[0].preparation_refused);
        }
    }
}

test "Linux CLI starts a script under RLIMIT_NOFILE=5" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = "print \"started\"\n" });
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ "/bin/sh", "-c", "ulimit -n 5 && exec \"$1\" child.xsh", "sh", candidate },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqualStrings("", result.stderr);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expectEqualStrings("started\n", result.stdout);
}

test "Linux CLI leaves a low descriptor budget available to scripts" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data =
        \\let a = unix.open_fd(p"/dev/null")?
        \\let b = unix.open_fd(p"/dev/null")?
        \\let c = unix.open_fd(p"/dev/null")?
        \\let d = unix.open_fd(p"/dev/null")?
        \\unix.close_fd(d)
        \\unix.close_fd(c)
        \\unix.close_fd(b)
        \\unix.close_fd(a)
        \\print "opened"
        \\
    });
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ "/bin/sh", "-c", "exec 3<&- 4<&- 5<&- 6<&-; ulimit -n 7 && exec \"$1\" child.xsh", "sh", candidate },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqualStrings("", result.stderr);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expectEqualStrings("opened\n", result.stdout);
}

test "Linux CLI preserves the inherited stack limit" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data =
        \\let limit = process.rlimit("stack")?
        \\print ${limit.soft ?? 0}
        \\
    });
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ "/bin/sh", "-c", "ulimit -S -s 4096 && exec \"$1\" child.xsh", "sh", candidate },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqualStrings("", result.stderr);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expectEqualStrings("4194304\n", result.stdout);
    const limited = try std.process.run(arena, testing.io, .{
        .argv = &.{ "/bin/sh", "-c", "ulimit -S -s 256 && exec \"$1\" child.xsh", "sh", candidate },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqualStrings("", limited.stderr);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, limited.term);
    try testing.expectEqualStrings("262144\n", limited.stdout);
}

test "Linux CLI handles legacy head option captures under an address-space cap" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "startup.xsh", .data = "assert true\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data =
        \\let pattern = rx"^-([0-9]+)(.*)$"
        \\assert pattern.captures("--bytes=-9223372036854775807").is_empty()
        \\assert pattern.captures("-42c") == ["-42c", "42", "c"]
        \\let count = rx"^([0-9]*)(.*)$"
        \\assert count.captures("9223372036854775807") == ["9223372036854775807", "9223372036854775807", ""]
        \\assert count.captures("M") == ["M", "", "M"]
        \\
    });
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ "/bin/sh", "-c",
            \\ulimit -c 0
            \\if ! (ulimit -v 100000); then exit 77; fi
            \\for limit in 50000 100000 150000 200000 250000 300000 350000 400000 450000 500000; do
            \\  if timeout -k 1 2 /bin/sh -c 'ulimit -v "$1" && exec "$2" startup.xsh' sh "$limit" "$1" >/dev/null 2>&1; then
            \\    ulimit -v "$((limit + 8000))" || exit
            \\    for i in 1 2 3 4 5 6 7 8 9 10; do
            \\      timeout -k 1 2 "$1" child.xsh || exit
            \\    done
            \\    exit 0
            \\  fi
            \\done
            \\exit 1
        , "sh", candidate },
        .cwd = .{ .dir = tmp.dir },
    });
    if (result.term == .exited and result.term.exited == 77) return error.SkipZigTest;
    try testing.expectEqualStrings("", result.stderr);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expectEqualStrings("", result.stdout);
}

test "invalid fallback receivers do not expose synthetic handler bindings" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "bad.xsh",
        \\proc bad() -> Result[Int] { let v = 42 ?? { fail f"bad: {.message}" }; Ok(v) }
    , .run);
    try testing.expect(result == .rejected);
    try testing.expectEqual(@as(usize, 1), result.rejected.diagnostics.len);
    try testing.expectEqualStrings("check.fallback-block-result", result.rejected.diagnostics[0].code);
}

test "Linux CLI lowers deep conditional and compound defaults on the standard stack" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var source: std.Io.Writer.Allocating = .init(arena);
    try source.writer.writeAll("pure step_0() -> Int { 7 }\n");
    for (1..81) |i| try source.writer.print(
        "pure step_{d}(value = if true {{ step_{d}() + 1 }} else {{ 0 }}) -> Int {{ value }}\n",
        .{ i, i - 1 },
    );
    try source.writer.writeAll("print step_80()\n");
    try source.writer.writeAll("print (1");
    for (0..100) |_| try source.writer.writeAll(" + 1");
    try source.writer.writeAll(")\n");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child.xsh", .data = source.written() });
    const candidate = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ "/bin/sh", "-c", "ulimit -c 0 && ulimit -S -s 8192 && exec \"$1\" child.xsh", "sh", candidate },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqualStrings("", result.stderr);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expectEqualStrings("87\n101\n", result.stdout);
}

test "nested scripts keep the runner working directory and a sanitized temporary path" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(testing.io, "root", .default_dir);
    const root = try tmp.dir.realPathFileAlloc(testing.io, "root", arena);
    const outcomes = try runScriptTests(arena,
        \\test t_name { |ctx|
        \\  test.expect(ctx, r"""pwd -P > "$0.cwd" """, status: 0, name: "../a/b:c")?
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expect(outcomes[0] == .passed);
    try tmp.dir.access(testing.io, "root/.._a_b_c-1", .{});
    const child_cwd = try tmp.dir.readFileAlloc(testing.io, "root/.._a_b_c-1.cwd", arena, .limited(64 * 1024));
    const runner_cwd = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, ".", arena);
    try testing.expectEqualStrings(runner_cwd, std.mem.trimEnd(u8, child_cwd, "\n"));
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "a", .{}));
}

test "a nested script still running at the test's time limit is killed and the test fails" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const started = std.Io.Clock.Timestamp.now(testing.io, .awake);
    const outcomes = try runScriptTests(arena,
        \\test t_hang { |ctx|
        \\  let r = test.run_script(ctx, "sleep 30")?
        \\}
        \\
    , root, .fromMilliseconds(200));
    try testing.expect(outcomes[0] == .failed);
    const elapsed = started.untilNow(testing.io).raw.toNanoseconds();
    try testing.expect(elapsed < 10 * std.time.ns_per_s);
}

test "the test context names the interpreter used for nested scripts" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test interpreter { |ctx|
        \\  assert ctx.xsh_bin == p"/bin/sh"
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expectEqual(zxsh.eval.TestOutcome.passed, outcomes[0]);
}

test "nested script byte output retains its bytes type" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test t_bytes { |ctx|
        \\  let result = test.run_script(ctx, "printf x")?
        \\  assert result.stdout_bytes == b"x"
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expect(outcomes[0] == .passed);
}


test "a value branch paired with an early return completes its function" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\pure branch(flag: Bool) -> Int { if flag { return 8 } else { 9 } }
        \\pure chain(n: Int) -> Int { if n == 1 { 8 } else if n == 2 { return 7 } else { return 9 } }
        \\print ${branch(true)} ${branch(false)} ${chain(1)} ${chain(2)} ${chain(3)}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("8 9 8 7 9\n", ran.stdout);
}

test "a fail statement or fail match arm in a test body fails that test" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test test_fail_arms {
        \\  let r: Result[Int] = Ok(1)
        \\  match r { Ok(c) => fail "code"; Err(e) => fail "y" }
        \\}
        \\test test_mixed_arms {
        \\  let r: Result[Int] = Ok(1)
        \\  match r { Ok(c) => print "ok"; Err(e) => fail "y" }
        \\}
        \\test test_fail {
        \\  fail "boom"
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expectEqual(@as(usize, 3), outcomes.len);
    try testing.expectEqual(zxsh.eval.TestOutcome.failed, outcomes[0]);
    try testing.expectEqual(zxsh.eval.TestOutcome.passed, outcomes[1]);
    try testing.expectEqual(zxsh.eval.TestOutcome.failed, outcomes[2]);
}

test "a value conditional whose branches both return early completes its function" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\pure branch(flag: Bool) -> Int { if flag { return 1; 5 } else { return 2; 6 } }
        \\print ${branch(true)} ${branch(false)}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqualStrings("1 2\n", ran.stdout);
}

test "return inference refuses an unanchored result and named recursion" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const cases = [_]struct { source: []const u8, refusal: []const u8 }{
        .{ .source = "pure again() { again() }\n", .refusal = "an inferred return variable absent from the parameters" },
        .{ .source = "proc again(value) { again(value: value) }\n", .refusal = "recursion with an inferred signature" },
    };
    for (cases) |case| {
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, case.refusal) != null);
            },
        }
    }
}

test "recursive proc completions blame the conflicting return without stream provenance" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const bare = "  return when depth == 0\n";
    const value = "  return Ok(depth) when depth == 3\n";
    const self = "proc descend(depth: Int) {\n";
    const recurse = "  descend(depth - 1)\n";
    const cases = [_]struct { source: []const u8, label: []const u8, where: []const u8, origin: ?[]const u8 }{
        .{ .source = self ++ bare ++ recurse ++ value ++ "}\n", .label = "expected Unit, found Int", .where = "return Ok(depth)", .origin = self },
        .{ .source = self ++ "  let rest = descend(depth - 1)\n" ++ value ++ bare ++ "}\n", .label = "incompatible recursive proc completions `Result[Int, Error]` and `Result[Unit, Error]`", .where = "return", .origin = null },
        .{ .source = "proc left(depth: Int) {\n" ++ bare ++ "  right(depth - 1)\n" ++ value ++ "}\nproc right(depth: Int) {\n  left(depth)\n}\n", .label = "expected Unit, found Int", .where = "return Ok(depth)", .origin = "proc right(depth: Int) {\n" },
    };
    for (cases) |case| {
        const result = try zxsh.prepare(arena, "recursive.xsh", case.source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqual(1, result.rejected.diagnostics.len);
        const d = result.rejected.diagnostics[0];
        try testing.expectEqualStrings("check.type-mismatch", d.code);
        try testing.expectEqualStrings(case.label, d.label);
        try testing.expectEqualStrings(case.where, case.source[d.span.start..d.span.end]);
        if (case.origin) |origin| {
            try testing.expectEqual(1, d.secondary.len);
            try testing.expectEqual(std.mem.indexOf(u8, case.source, origin).? + origin.len - 2, d.secondary[0].span.start);
        } else try testing.expectEqual(0, d.secondary.len);
    }
}

test "a typed failure cannot complete a recursive proc with a bare return" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    try expectDiagnostic(state.allocator(),
        \\proc value() -> Result[Unit, Str] { Ok() }
        \\proc descend(depth: Int) {
        \\  return when depth == 0
        \\  descend(depth - 1)
        \\  return value() when depth == 3
        \\}
    , "check.type-mismatch");
}

test "bare returns agree with direct and mutual recursive Unit calls" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc descend(depth: Int) {
        \\  return when depth == 0
        \\  descend(depth - 1)
        \\}
        \\proc left(depth: Int) {
        \\  return when depth == 0
        \\  right(depth - 1)
        \\}
        \\proc right(depth: Int) { left(depth) }
        \\descend(2)
        \\left(3)
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
}

test "a mutually recursive proc checks the effect bound of a peer call" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\proc left(value, count) [] {
        \\  if count == 0 { return value }
        \\  right(value, count - 1)
        \\}
        \\proc right(value, count) [io] {
        \\  if count == 0 { print "right"; return value }
        \\  left(value, count - 1)
        \\}
        \\let number = left(17, 3)?
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| {
            for (rejected.diagnostics) |diagnostic| {
                if (!std.mem.eql(u8, diagnostic.code, "check.effect-violation")) continue;
                try testing.expectEqualStrings("right(value, count - 1)", source[diagnostic.span.start..diagnostic.span.end]);
                return;
            }
            return error.TestUnexpectedResult;
        },
    }
}

test "forward inference refuses unchecked globals and later declarations" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const cases = [_]struct { source: []const u8, code: []const u8, message: []const u8 }{
        .{ .source = "print \"MUST-NOT-RUN\"\nlet value = later()\nlet future = 3\npure later() { future }\n", .code = "zxsh.unsupported", .message = "forward inference with an unavailable declaration-scope name" },
        .{ .source = "let value = later()\npure later() { future }\nlet future = 3\n", .code = "zxsh.unsupported", .message = "forward inference with an unavailable declaration-scope name" },
        .{ .source = "let value = later()\npure later() { return future }\nlet future = 3\n", .code = "zxsh.unsupported", .message = "forward inference with an unavailable declaration-scope name" },
    };
    for (cases) |case| switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", case.source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            for (r.diagnostics) |diagnostic| {
                if (std.mem.eql(u8, diagnostic.code, case.code) and std.mem.indexOf(u8, diagnostic.message, case.message) != null) break;
            } else return error.TestUnexpectedResult;
        },
    };
}

test "forward inference bounds chains" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var source: std.Io.Writer.Allocating = .init(arena);
    try source.writer.writeAll("let answer = f0()\n");
    for (0..70) |i| try source.writer.print("pure f{d}() {{ f{d}() }}\n", .{ i, i + 1 });
    try source.writer.writeAll("pure f70() { 1 }\n");
    switch (try zxsh.prepare(arena, "t.xsh", source.written(), .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            for (r.diagnostics) |diagnostic| {
                if (std.mem.eql(u8, diagnostic.code, "zxsh.unsupported")) break;
            } else return error.TestUnexpectedResult;
        },
    }
}

test "inference preserves conflict locations and rejects recursive types" {
    const infer = @import("infer.zig");
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var table = try types.Table.init(arena);
    var solver: infer.Solver = .{ .arena = arena, .table = &table };
    const origin: @import("source.zig").Span = .{ .start = 1, .end = 2 };
    const established: @import("source.zig").Span = .{ .start = 3, .end = 4 };
    const variable = try solver.fresh(origin);
    try testing.expect(table.isOpen(variable));
    const list = try table.list(arena, variable);
    try testing.expect(table.isOpen(list));
    try testing.expectEqual(.conflict, std.meta.activeTag(try solver.unify(variable, list, established)));
    try testing.expectEqual(.ok, std.meta.activeTag(try solver.unify(variable, .int, established)));
    const conflict = try solver.unify(variable, .str, .{ .start = 5, .end = 6 });
    try testing.expectEqual(.conflict, std.meta.activeTag(conflict));
    try testing.expectEqual(origin.start, conflict.conflict.origin.start);
    try testing.expectEqual(established.start, conflict.conflict.established.start);
    try testing.expectEqual(types.Type.int, solver.resolve(variable));
    const unanchored = try solver.fresh(.{ .start = 7, .end = 8 });
    var concrete_params = [_]types.Type{.int};
    try testing.expectError(error.UnanchoredVariable, solver.generalize(&concrete_params, unanchored, &.{}));
    try testing.expectEqual(@as(?types.Type, null), try solver.concrete(unanchored, &.{}, &.{}));
    try testing.expectEqual(@as(?types.Type, .str), try solver.concrete(unanchored, &.{unanchored}, &.{.str}));
}


test "an inferred field projection requires a record receiver" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "pure field(value) { value.name }\nprint field(1)\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.field-access", r.diagnostics[0].code);
            try testing.expectEqualStrings("field(1)", source[r.diagnostics[0].span.start..r.diagnostics[0].span.end]);
        },
    }
}


test "an unanchored inferred fallback specializes per call" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure f(value, default) { value ?? default }
        \\let missing: Int? = null
        \\let present: Str? = "x"
        \\assert f(missing, 3) == 3
        \\assert f(present, "y") == "x"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}


test "record-shaped literals take Map context from returns, list items and assignments" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error E = Missing(code: Int)
        \\pure ret() -> Map[Int] { return {answer: 42} }
        \\pure tail() -> Map[Int] { {answer: 43} }
        \\pure res() -> Result[Map[Int], E] { {first: 4} }
        \\pure nested(input: List[Map[Int]]) -> List[Map[Int]] { input }
        \\assert ret().get("answer")? == 42
        \\assert tail().get("answer")? == 43
        \\assert res()?.get("first")? == 4
        \\assert nested([{answer: 45}, {answer: 46}])[1].get("answer")? == 46
        \\var replaced: Map[Int] = {answer: 48}
        \\replaced = {answer: 49}
        \\assert replaced.get("answer")? == 49
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}


test "a test iterating a typed Result map source propagates its failure" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\error E = Missing(code: Int)
        \\pure good() -> Result[Map[Int], E] {
        \\  let m: Map[Int] = {first: 4}
        \\  m
        \\}
        \\pure bad() -> Result[Map[Int], E] { Err(.Missing(code: 7)) }
        \\test test_good {
        \\  let wrapped = good()
        \\  assert [entry.value for entry in wrapped] == [4]
        \\}
        \\test test_bad {
        \\  let wrapped = bad()
        \\  assert [entry.value for entry in wrapped] == [4]
        \\}
        \\
    , root, .fromSeconds(60));
    try testing.expectEqual(@as(usize, 2), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
    try testing.expect(outcomes[1] == .failed);
}


test "an Err pattern test with an unqualified record variant takes the family from the value" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\error E = Missing(message: Str)
        \\let failure: Result[Int, E] = Err(.Missing(message: "missing"))
        \\assert failure is Err(.Missing {message: "missing"})
        \\let other = failure is Err(.Missing {message: "other"})
        \\assert !other
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "literal and literal record pattern tests prepare and a record payload binding is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "let n = 3\nlet matched = n is 3\n", .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    }
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "let nested = Ok({answer: 42})\nlet matched = nested is Ok({answer: 42})\n", .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    }
    const source =
        \\let nested = Ok({answer: 42})
        \\let answer = 42
        \\let matched = nested is Ok({answer: answer})
        \\
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "this `is` pattern") != null);
        },
    }
}


test "try before a run.stream form is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "let lines = try run.stream --text sh -c \"echo one\"\nprint (lines is Ok(_))\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "`try` before `run.stream`") != null);
        },
    }
}

test "two levels of failed generic arithmetic identify the unsupported recovery" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\pure add(value) { value + 1 }
        \\pure outer(value) { add("bad") + add(value) }
        \\let n = outer(false)
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 3), r.diagnostics.len);
            try testing.expectEqualStrings("check.operator-type", r.diagnostics[0].code);
            try testing.expectEqualStrings("check.operator-type", r.diagnostics[1].code);
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[2].code);
        },
    }
}


test "a var store involving an inferred type is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "pure store(value) { var local = value; local = true; local }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "a var store involving an inferred type") != null);
        },
    }
}


test "inferred values in nullable storage and parameters are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const cases = [_]struct { source: []const u8, refusal: []const u8 }{
        .{ .source = "pure f(value, enabled) { if enabled != null { let item: Str? = value; item } else { null } }\n", .refusal = "an inferred value in nullable storage" },
        .{ .source = "pure f(value) { let item: UInt? = value; item }\n", .refusal = "an inferred value in nullable storage" },
        .{ .source = "pure f(value) -> Str? { value }\n", .refusal = "an inferred value in nullable storage" },
        .{ .source = "pure want(value: UInt?) -> Int { 1 }\npure f(value, enabled) { let present = enabled != null; if present { want(value) } else { 1 } }\n", .refusal = "an open argument to a nullable parameter" },
    };
    for (cases) |case| {
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, case.refusal) != null);
            },
        }
    }
}


test "methods that require inferred receiver constraints are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const cases = [_]struct { source: []const u8, refusal: []const u8 }{
        .{ .source = "pure f(value) { value.upper() }\n", .refusal = "method `upper` on an inferred type" },
        .{ .source = "pure f(value) { value.exists() }\n", .refusal = "method `exists` on an inferred type" },
        .{ .source = "pure f(value) { value.trim(mode: 1) }\n", .refusal = "method `trim` on an inferred type" },
    };
    for (cases) |case| {
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, case.refusal) != null);
            },
        }
    }
}

test "composing calls that return an inferred receiver preserves the reference refusal" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const sources = [_][]const u8{
        \\pure parent(value) { value.parent() }
        \\pure nested(value) { var first = parent(value); parent(first) }
        ,
        \\pure trimmer(value) { value.trim() }
        \\pure nested(value) { trimmer(trimmer(value)) }
        ,
    };
    for (sources) |source| switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "an inferred method result passed to a generic function") != null);
        },
    };
}


test "an early-fixed local does not relabel an unrelated annotation mismatch" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\pure f() {
        \\  var inferred = null
        \\  let _ = inferred ?? 4
        \\  let wrong: Bool = "not a boolean"
        \\  wrong
        \\}
        \\print f()
    ;
    switch (try zxsh.prepare(state.allocator(), "early-fix.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
            const diagnostic = result.diagnostics[0];
            try testing.expectEqualStrings("check.type-mismatch", diagnostic.code);
            try testing.expectEqualStrings("expected Bool, found Str", diagnostic.label);
            try testing.expectEqualStrings("\"not a boolean\"", source[diagnostic.span.start..diagnostic.span.end]);
        },
    }
}

test "an inferred fallback keeps the independent projection mismatch" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\type Settings = {write_out: Str?, items: List[Str?]}
        \\pure consume(items: List[Str]) { items.len() }
        \\pure finish(settings) { let _ = consume(settings.items); settings.write_out ?? "" }
        \\pure caller(settings: Settings) -> Str {
        \\  if settings.write_out != null { finish(settings) } else { "empty" }
        \\}
        \\let settings: Settings = {write_out: "yes", items: [null]}
        \\let _ = caller(settings)
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
            try testing.expectEqualStrings("callable application requirement failed: field projection requires Str, found Str?", r.diagnostics[0].message);
        },
    }
}

test "a refused inferred return preserves independent diagnostics" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\pure broken(value, index) { value[index] }
        \\pure caller() -> Int { broken(1, 0) }
        \\pure independent() -> Str { 1 }
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 2), r.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[1].code);
        },
    }
}

test "an errored inferred return does not cause caller mismatches" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\pure broken() { missing }
        \\pure caller() -> Str { broken() }
        \\pure independent() -> Str { 1 }
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 2), r.diagnostics.len);
            try testing.expectEqualStrings("check.unresolved-name", r.diagnostics[0].code);
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[1].code);
        },
    }
}

test "inferred negation rejects a Duration argument during checking" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "pure negate(value) { -value }\nprint negate(2s)\n";
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.operator-type", r.diagnostics[0].code);
            try testing.expectEqualStrings("negate(2s)", source[r.diagnostics[0].span.start..r.diagnostics[0].span.end]);
        },
    }
}


test "indexing an inferred type with an inferred key is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "pure at(values, index) { values[index] }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "indexing an inferred type") != null);
        },
    }
}


test "a concrete default fixes an inferred parameter type" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "pure f(value = 1) -> Int { value }\nlet _ = f(\"wrong\")\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
            try testing.expectEqualStrings("expected Int, found Str", r.diagnostics[0].label);
        },
    }
}

test "mutable local bindings in defaults are refused before lowering" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "pure f(value = { var x = 1; x += 1; x }) -> Int { value }\nprint ${f()}\n";
    switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, result.diagnostics[0].message, "local bindings in this parameter default") != null);
        },
    }
}

test "recursive default graphs refuse instead of endlessly creating frames" {
    const cases = [_][]const u8{
        "pure recur(value: Int = recur()) -> Int { value }\nprint ${recur()}\n",
        "pure a(value: Int = b()) -> Int { value }\npure b(value: Int = a()) -> Int { value }\nprint ${a()}\n",
    };
    for (cases) |source| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| {
                try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, result.diagnostics[0].message, "deeply nested parameter defaults") != null);
            },
        }
    }
}

test "conditional defaults with mutable local bindings are refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "pure f(value = if true { var x = 1; x += 1; x } else { 0 }) -> Int { value }\nprint ${f()}\n";
    switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, result.diagnostics[0].message, "local bindings in this parameter default") != null);
        },
    }
}

test "the verifier checks deep default frame result types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var source: std.Io.Writer.Allocating = .init(arena);
    try source.writer.writeAll("pure step_0() -> Int { 7 }\n");
    for (1..80) |i| try source.writer.print("pure step_{d}(value = step_{d}()) -> Int {{ value }}\n", .{ i, i - 1 });
    try source.writer.writeAll("print ${step_79()}\n");
    var m = try Mutable.init(arena, try prepared(arena, source.written()));
    const frame = for (m.functions, 0..) |function, index| {
        if (std.mem.eql(u8, function.name, "<default>")) break index;
    } else return error.TestUnexpectedResult;
    m.functions[frame].ret = .str;
    try expectRejected(arena, m.program(), "call result slot does not match the return type");
}

test "the verifier checks deep default frame captures" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var source: std.Io.Writer.Allocating = .init(arena);
    try source.writer.writeAll("var seed = 5\npure step_0(value = seed) -> Int { value }\n");
    for (1..80) |i| try source.writer.print("pure step_{d}(value = step_{d}()) -> Int {{ value }}\n", .{ i, i - 1 });
    try source.writer.writeAll("print ${step_79()}\n");
    var m = try Mutable.init(arena, try prepared(arena, source.written()));
    const frame = for (m.functions, 0..) |function, index| {
        if (std.mem.eql(u8, function.name, "<default>") and function.captures.len != 0) break index;
    } else return error.TestUnexpectedResult;
    m.functions[frame].captures.len = 0;
    try expectRejected(arena, m.program(), "a function accesses a global it does not capture");
}

test "a forward default cannot use a global that has not been checked" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\let _ = choose()
        \\let default_value = 4
        \\pure choose(value = default_value) -> Int { value }
        \\
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, result.diagnostics[0].message, "forward inference") != null);
        },
    }
}


test "untyped entry parameters are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for ([_][]const u8{
        "pure main(value) { value }\n",
        "proc main(value) {}\n",
        "cli main(value) {}\n",
    }) |source| {
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "an untyped entry parameter") != null);
            },
        }
    }
}


test "exported inferred proc parameters are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "export proc save(value) {}\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "an exported inferred proc parameter") != null);
        },
    }
}

test "propagation after a statement block is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "proc f() { if true {}? }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code),
    }
}


test "stream yield checks a captured optional against its declared item type" {
    const source =
        \\var value: Str? = "ready"
        \\let available = value != null
        \\stream later() [] -> Stream[Str] { guard available else { return }; yield value }
    ;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
            const value_start = std.mem.indexOf(u8, source, "yield value").? + "yield ".len;
            try testing.expectEqual(@as(u32, @intCast(value_start)), r.diagnostics[0].span.start);
        },
    }
}

test "a list pipeline invalidates a captured mutable proof" {
    const source =
        \\var value: Str? = "ready"
        \\let available = value != null
        \\guard available else { exit 1 }
        \\[1] |> each { |_| value = null }
        \\let checked: Str = value
    ;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code);
            const value_start = std.mem.indexOf(u8, source, "let checked: Str = value").? + "let checked: Str = ".len;
            try testing.expectEqual(@as(u32, @intCast(value_start)), r.diagnostics[0].span.start);
        },
    }
}

test "an implicit callback result cannot hide a fallible proc" {
    const source =
        \\proc check() [error] { assert false }
        \\proc relay(callback) { callback(); 1 }
        \\let recovered = relay(check) ?? 0
    ;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "an implicit callback result with fallible completion") != null);
        },
    }
}

test "empty list pipelines check callbacks with an inferred item type" {
    const sources = [_][]const u8{
        "[] |> each { |_| print \"unused\" }\n",
        "[] |> each { |item| let copy: Int = item }\n",
    };
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for (sources) |source| switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => {},
        .rejected => |r| {
            for (r.diagnostics) |d| std.debug.print("unexpected diagnostic {s}: {s}\n", .{ d.code, d.message });
            return error.TestUnexpectedResult;
        },
    };
}

test "unresolved mutable lists in native tests identify the material type and its origin" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const sources = [_][]const u8{
        "test empty { var seen = []; assert seen.len() == 0 }",
        "test empty { var seen = []; assert true }",
    };
    for (sources) |source| switch (try zxsh.prepare(state.allocator(), "t.xsh", source, .tests)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
            const diagnostic = result.diagnostics[0];
            try testing.expectEqualStrings("check.local-inference", diagnostic.code);
            try testing.expectEqualStrings("material type needs an annotation", diagnostic.message);
            try testing.expectEqualStrings("[]", result.source.slice(diagnostic.span));
            try testing.expectEqual(@as(usize, 1), diagnostic.secondary.len);
            try testing.expectEqualDeep(diagnostic.span, diagnostic.secondary[0].span);
            try testing.expectEqualStrings("type inference started here", diagnostic.secondary[0].label);
        },
    };
}

test "a proc call inside a list pipeline requires the error effect" {
    const source =
        \\proc show(item: Int) [io] { print $item }
        \\proc go() [io] { [1] |> each { |item| show(item) } }
        \\go()
    ;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings("check.effect-violation", r.diagnostics[0].code);
            try testing.expectEqualStrings("statement failure propagation requires the `error` effect", r.diagnostics[0].message);
        },
    }
}

test "a generic callable list cannot escape as a value" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "pure identity(value) { value }\nlet f = [identity]\nlet escape = f\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "a generic callable used as a value") != null);
        },
    }
}


test "an inferred stream rest parameter is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "stream f(...values) -> Int { yield 1 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "this inferred stream parameter") != null);
        },
    }
}


test "iteration over an inferred non-List type is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "pure f(values) { for value in values { let _ = value }; 1 }\nlet result = f(\"text\")\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "iteration over an inferred type") != null);
        },
    }
}


test "path interpolation of an inferred parameter requires a displayable argument" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "pure f(value) { fp\"{value}\" }\nlet shown = f(3)\n", .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    }
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "pure f(value) { fp\"{value}\" }\nlet shown = f([1])\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| try testing.expectEqualStrings("check.type-mismatch", r.diagnostics[0].code),
    }
}


test "destructuring an inferred type is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "pure unpack(x) { let {value} = {value: x}; value }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "destructuring an inferred type") != null);
        },
    }
}


test "an inferred assertion operand is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "pure f(value) -> Result[Int] { assert value; 1 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "an inferred assertion operand") != null);
        },
    }
}

test "deferred assertions are checked in their callable context" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    _ = try prepared(arena, "proc f() [error] { defer { assert true } }\nf()\n");
    switch (try zxsh.prepare(arena, "t.xsh", "pure f() -> Int { defer { assert true }; 1 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expectEqualStrings("defer in a pure function is not supported by zxsh yet", r.diagnostics[0].message);
        },
    }
}

test "an exit in defer does not replace an explicit exit" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc work() {
        \\  defer { exit 4 }
        \\  exit 0
        \\}
        \\work()
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("cleanup error [abort] at t.xsh:2:11: script aborted with status 4\n", ran.stderr);
}

test "an assertion replacing explicit exit includes the cleanup excerpt" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const entry = try runCounted(arena, "defer { assert false }\nexit 7\n", &.{});
    try testing.expectEqual(@as(u8, 3), entry.status);
    try testing.expectEqualStrings(
        \\err[runtime.error]: assertion failed: false: evaluated to false
        \\  t.xsh:1:16
        \\  defer { assert false }
        \\                 ^^^^^
        \\err: AssertionError.Failed: assertion failed: false: evaluated to false
        \\executable: zxsh
        \\at t.xsh:1:16-1:21
        \\
    , entry.stderr);
    const called = try runCounted(arena,
        \\proc work() {
        \\  defer { assert false, "cleanup" }
        \\  exit 3
        \\}
        \\work()
    , &.{});
    try testing.expectEqual(@as(u8, 3), called.status);
    try testing.expect(std.mem.startsWith(u8, called.stderr, "err[runtime.error]: assertion failed: false: cleanup\n"));
    try testing.expect(std.mem.endsWith(u8, called.stderr, "call path:\n  1. proc work at t.xsh:5:1-5:7\n"));
}

test "assertion cleanup inside recovery is refused before lowering" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\let condition = false
        \\let captured = try {
        \\  defer { assert condition, "cleanup failure" }
        \\  assert condition, "primary assertion"
        \\}
    ;
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
            try testing.expect(std.mem.indexOf(u8, result.diagnostics[0].message, "an assertion in a deferred action inside a try block") != null);
        },
    }
}


test "inferred nested or null optional types are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const prefix = "pure maybe(flag, value) { if flag { value } else { null } }\n";
    for ([_][]const u8{
        "let value: Str? = \"x\"\nlet result = maybe(true, value)\n",
        "let result = maybe(true, null)\n",
        "pure hide(value) { let _ = maybe(true, value); 1 }\nlet value: Str? = \"x\"\nlet result = hide(value)\n",
    }) |tail| {
        const source = try std.mem.concat(arena_state.allocator(), u8, &.{ prefix, tail });
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "an inferred nested or null optional type") != null);
            },
        }
    }
}

test "Unit values flow through inferred generic data" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure unit() -> Unit {}
        \\pure maybe(flag: Bool) { if flag { unit() } else { null } }
        \\pure box(value) { [value] }
        \\pure identity(value) { value }
        \\pure choose(flag, value) { if flag { value } else { null } }
        \\let present = maybe(true)
        \\let absent = maybe(false)
        \\let boxed = box(unit())
        \\let same = identity(unit())
        \\let chosen = choose(true, unit())
        \\let skipped = choose(false, unit())
        \\print "${present == unit()} ${absent == null} ${boxed == [unit(), unit()]} ${boxed.len()} ${same == unit()} ${chosen == unit()} ${skipped == null}"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("true true false 1 true true true\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "Unit values used as inferred data are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for ([_][]const u8{
        "pure unit() -> Unit {}\npure optional_list(flag, value) { if flag { [{value: value}] } else { null } }\nlet a = optional_list(true, unit())\n",
        "pure unit() -> Unit {}\npure nested(value) { [{value: value}] }\nlet result = nested(unit())\n",
        "pure unit() -> Unit {}\npure pair(first, second) { {first: first, second: second} }\nlet result = pair(1, unit())\n",
        "pure unit() -> Unit {}\npure maybe(flag, value) { if flag { {value: value} } else { null } }\nlet result = maybe(true, unit())\n",
        "pure unit() -> Unit {}\npure pack(value) { {value: value} }\nlet result = pack(unit())\n",
    }) |source| {
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "a Unit value used as data") != null);
                for (r.diagnostics) |d| try testing.expect(!std.mem.startsWith(u8, d.code, "check."));
            },
        }
    }
}


test "boolean uses of an inferred compound type are named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for ([_][]const u8{
        "pure f(value) { if [value] { 1 } else { 2 } }\n",
        "pure f(value) { ![value] }\n",
        "pure f(value) { [value] and true }\n",
    }) |source| {
        switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |r| {
                try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
                try testing.expect(std.mem.indexOf(u8, r.diagnostics[0].message, "a boolean use of an inferred compound type") != null);
            },
        }
    }
}

fn nestedListChain(arena: std.mem.Allocator, count: usize, inferred: bool) ![]const u8 {
    var source: std.Io.Writer.Allocating = .init(arena);
    const w = &source.writer;
    if (inferred) try w.writeAll("pure wrap(x) { [x] }\n");
    for (0..count) |i| {
        try w.print("let v{d} = ", .{i});
        if (inferred) try w.writeAll("wrap(") else try w.writeByte('[');
        if (i == 0) try w.writeByte('1') else try w.print("v{d}", .{i - 1});
        if (inferred) try w.writeAll(")\n") else try w.writeAll("]\n");
    }
    try w.print("print (v{d} == v{d})\n", .{ count - 1, count - 1 });
    return source.written();
}

test "nested literal and inferred types respect the depth limit" {
    for ([_]bool{ false, true }) |inferred| {
        for ([_]usize{ 256, 257, if (inferred) 2000 else 300 }) |count| {
            var state: std.heap.ArenaAllocator = .init(testing.allocator);
            defer state.deinit();
            const arena = state.allocator();
            const source = try nestedListChain(arena, count, inferred);
            switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
                .program => if (count != 256) return error.TestUnexpectedResult,
                .rejected => |r| {
                    if (count == 256) return error.TestUnexpectedResult;
                    try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
                    var found = false;
                    for (r.diagnostics) |d| {
                        if (std.mem.eql(u8, d.code, "zxsh.unsupported") and std.mem.indexOf(u8, d.message, "a type nested deeper than 256 levels") != null) {
                            try testing.expectEqual(@as(u32, if (inferred) 258 else 257), r.source.position(d.span.start).line);
                            found = true;
                        }
                    }
                    try testing.expect(found);
                },
            }
        }
    }
}

test "formatting a verified type table does not recurse on its depth" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var descs: std.ArrayList(ir.types.Desc) = .empty;
    try descs.appendNTimes(arena, .scalar, ir.Type.builtin_count);
    var ty: ir.Type = .int;
    var expected: std.Io.Writer.Allocating = .init(arena);
    for (0..300) |_| {
        const next: ir.Type = @enumFromInt(descs.items.len);
        try descs.append(arena, .{ .list = ty });
        ty = next;
        try expected.writer.writeAll("List[");
    }
    try expected.writer.writeAll("Int");
    for (0..300) |_| try expected.writer.writeByte(']');
    const view: ir.types.View = .{ .descs = descs.items };
    try testing.expect(view.malformed() == null);
    try testing.expectEqualStrings(expected.written(), try view.name(arena, ty));
}

test "type formatting preserves nested compound shapes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var table = try types.Table.init(arena);
    const list = try table.list(arena, .int);
    const map = try table.map(arena, .str, list);
    const optional = try table.optional(arena, .bool);
    const record = (try table.record(arena, &.{ .{ .name = "b", .ty = optional }, .{ .name = "a", .ty = map } })).?;
    const result = try table.result(arena, record);
    try testing.expectEqualStrings("Result[{a: Map[Str, List[Int]], b: Bool?}, Error]", try table.name(arena, result));
    const union_type = try table.@"union"(arena, &.{ .int, .str });
    try testing.expectEqualStrings("Union[Int, Str]", try table.name(arena, union_type));
}

test "test runner recognizes options and rejects unknown options" {
    const duration = @import("cli.zig").parseDuration;
    try testing.expectEqual(@as(?u64, std.math.maxInt(u64)), duration("18446744073709551615ms"));
    try testing.expectEqual(@as(?u64, 10_000), duration("+10s"));
    for ([_][]const u8{ "18446744073709551616ms", "18446744073709551615h", "-0ms", "1_000ms" }) |invalid| {
        try testing.expectEqual(@as(?u64, null), duration(invalid));
    }
    const xsht = @import("main_xsht.zig");
    try testing.expectEqual(xsht.TestOption.keep_temp, xsht.testOption("--keep-temp"));
    try testing.expectEqual(xsht.TestOption.timeout, xsht.testOption("--timeout"));
    try testing.expectEqual(xsht.TestOption.events_jsonl, xsht.testOption("--events-jsonl"));
    try testing.expectEqual(xsht.TestOption.exact_id, xsht.testOption("--exact-id"));
    try testing.expectEqual(xsht.TestOption.coverage, xsht.testOption("--cov"));
    try testing.expectEqual(xsht.TestOption.coverage_json, xsht.testOption("--cov-json"));
    try testing.expectEqual(xsht.TestOption.api, xsht.testOption("--api"));
    try testing.expectEqual(xsht.TestOption.exact, xsht.testOption("--exact"));
    try testing.expectEqual(xsht.TestOption.list, xsht.testOption("--list"));
    try testing.expectEqual(xsht.TestOption.help, xsht.testOption("--help"));
    try testing.expectEqual(xsht.TestOption.help, xsht.testOption("-h"));
    try testing.expectEqual(xsht.TestOption.file, xsht.testOption("file.xsh"));
    try testing.expectEqual(xsht.TestOption.unknown, xsht.testOption("--bogus"));
    try testing.expectEqual(xsht.TestOption.unknown, xsht.testOption("-x"));
}

test "test runner fail-fast stops across discovered files" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(testing.io, "tests", .default_dir);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "tests/a.xsh", .data = "test first { assert false }\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "tests/b.xsh", .data = "test second { assert true }\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "test", "--fail-fast" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, result.term);
    try testing.expect(std.mem.startsWith(u8, result.stdout, "running 2 tests\ntests/a.xsh::first ... FAILED\n"));
    try testing.expect(std.mem.indexOf(u8, result.stdout, "tests/b.xsh::second") == null);
    try testing.expect(std.mem.endsWith(u8, result.stdout, "test result: FAILED. 0 passed; 1 failed; 0 skipped\n"));
}

test "lint directory selects one root for an import cycle" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a.xsh", .data = "use b\n##! A module.\n## This comment is not attached to an export.\nlet a = 1\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "b.xsh", .data = "use a\n##! B module.\n## This comment is not attached to an export.\nlet b = 1\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "." },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 2 }, result.term);
    var occurrences: usize = 0;
    var rest = result.stderr;
    while (std.mem.indexOf(u8, rest, "parse.module-cycle")) |found| {
        occurrences += 1;
        rest = rest[found + "parse.module-cycle".len ..];
    }
    if (occurrences != 1) std.debug.print("{s}", .{result.stderr});
    try testing.expectEqual(@as(usize, 1), occurrences);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "xsht lint: 2 files") != null);
}

test "lint directory covers a cyclic component behind an unreachable member" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a.xsh", .data = "" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "y.xsh", .data = "use z\nlet lint_y = 1\nprint $lint_y\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "z.xsh", .data = "use y\nuse a\nlet lint_z = 1\nprint $lint_z\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "." },
        .cwd = .{ .dir = tmp.dir },
    });
    if (result.term != .exited or result.term.exited != 2) std.debug.print("{s}", .{result.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 2 }, result.term);
    var occurrences: usize = 0;
    var rest = result.stderr;
    while (std.mem.indexOf(u8, rest, "parse.module-cycle")) |found| {
        occurrences += 1;
        rest = rest[found + "parse.module-cycle".len ..];
    }
    if (occurrences != 1) std.debug.print("{s}", .{result.stderr});
    try testing.expectEqual(@as(usize, 1), occurrences);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "xsht lint: 3 files") != null);
}

test "lint only filtering does not fail on an unselected warning" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "warning.xsh", .data = "enum Tok { A, B }\nproc show(t: Tok) {\n  match t {\n    A => print a\n    B => print b\n    A => print again\n  }\n}\nshow(A)\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.dead-code", "warning.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (result.term != .exited or result.term.exited != 0) std.debug.print("{s}", .{result.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "unreachable-match-arm") == null);
}

test "unsorted import help keeps the replacement newline" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "imports.xsh", .data = "use json\nuse env\nuse fs\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.unsorted-imports", "imports.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, result.term);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "help: sort import block -> use env\nuse fs\nuse json\n\n") != null);
}

test "lint top-level const order and inferred private effects match their mutability boundaries" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "mutable.xsh", .data = "proc mark() [] {}\nvar selected = 0\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "immutable.xsh", .data = "proc mark() [] {}\nlet selected = 0\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "empty-effects.xsh", .data = "proc mark(message: Str) [] { print $message }\nmark(\"x\")\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const mutable = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.organize-top-level-consts", "mutable.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (mutable.term != .exited or mutable.term.exited != 0) std.debug.print("{s}", .{mutable.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, mutable.term);
    const immutable = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.organize-top-level-consts", "immutable.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, immutable.term);
    try testing.expect(std.mem.indexOf(u8, immutable.stderr, "lint.organize-top-level-consts") != null);
    const effects = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.prefer-inferred-private-effects", "empty-effects.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (effects.term != .exited or effects.term.exited != 1) std.debug.print("{s}", .{effects.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, effects.term);
    try testing.expect(std.mem.indexOf(u8, effects.stderr, "lint.prefer-inferred-private-effects") != null);
}

test "path lint edits keep text boundaries and different chmod targets" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const header = "proc install(key: Path, other: Path) [fs, error] {\n";
    const unchanged =
        \\  print (key.display().starts_with("lib/")) (key.display() == "a\u{fffd}")
        \\  key.write("keep")?
        \\  other.chmod(0o640)?
        \\  key.remove(missing_ok: false)
        \\}
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "case.xsh", .data = header ++
        \\  key.write("secret")?
        \\  key.chmod(0o600)?
        \\  print ("file" != key.metadata()?.kind) (key.display() == "key")
        \\  print (key.display().starts_with("/")) (bytes.from_text(key.display()).len())
        \\  key.remove(missing_ok: true)
        \\
    ++ unchanged });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-write-mode,lint.prefer-path-kind,lint.path-display-equality,lint.path-text-query,lint.path-display-sink,lint.redundant-default", "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    const fixed = try tmp.dir.readFileAlloc(testing.io, "case.xsh", arena, .limited(4096));
    try testing.expectEqualStrings(header ++
        \\  key.write("secret", mode: 0o600)?
        \\  print (! key.is_file()?) (key == "key")
        \\  print (key.starts_with(p"/")) (key.bytes().len())
        \\  key.remove()
        \\
    ++ unchanged, fixed);
}

test "search path extension is a manual hint only for the same variable" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const source =
        \\proc show(root: Path) [env] {
        \\  let vars = {PATH: f"{root}:/bin:{e"PATH" ?? ""}", OTHER: f"/bin:{e"PATH" ?? ""}"}
        \\  print $vars.PATH
        \\}
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "case.xsh", .data = source });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-env-path-list", "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expectEqual(1, std.mem.count(u8, result.stderr, "lint.prefer-env-path-list"));
    try testing.expect(std.mem.indexOf(u8, result.stderr, "[root, p\"/bin\", @env.PathList.PATH ?? []]") != null);
    const fixed = try tmp.dir.readFileAlloc(testing.io, "case.xsh", arena, .limited(4096));
    try testing.expectEqualStrings(source, fixed);
}

test "lint fixes scoped interpolation, statement exits and configured stage wrappers" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const literals =
        \\let inert = r"{person.name}"
        \\let missing = "{person.name} {unbound}"
        \\let call = "{person.name.len()}"
        \\let escaped = "{{person.name}}"
        \\print $title $joined $inert $missing $call $escaped
        \\
    ;
    const inputs = [_]struct { rules: []const u8, before: []const u8, after: []const u8 }{
        .{
            .rules = "lint.missing-f-prefix,lint.prefer-const",
            .before =
            \\let person = {name: "n"}
            \\let dir = p"/tmp"
            \\let title = "{person.name}"
            \\let joined = p"{dir}/part"
            \\
            ++ literals,
            .after =
            \\const person = {name: "n"}
            \\const dir = p"/tmp"
            \\let title = f"{person.name}"
            \\let joined = fp"{dir}/part"
            \\const inert = r"{person.name}"
            \\let missing = "{person.name} {unbound}"
            \\const call = "{person.name.len()}"
            \\const escaped = "{{person.name}}"
            \\print $title $joined $inert $missing $call $escaped
            \\
            ,
        },
        .{
            .rules = "check.removed-abort",
            .before = "proc stop(code: Int) {\n  abort(code + 1)\n}\nstop(4)\n",
            .after = "proc stop(code: Int) {\n  exit code + 1\n}\nstop(4)\n",
        },
        .{
            .rules = "lint.stage-callable",
            .before =
            \\pure inc(x: Int) -> Int { x + 1 }
            \\let sorted = [2, 1] |> sort-by(desc: true) { |n| inc(n) }
            \\let other = [2, 1] |> sort-by(desc: true) { |n| inc(n + 1) }
            \\print sorted[0] other[0]
            \\
            ,
            .after =
            \\pure inc(x: Int) -> Int { x + 1 }
            \\let sorted = [2, 1] |> sort-by(desc: true, block: inc)
            \\let other = [2, 1] |> sort-by(desc: true) { |n| inc(n + 1) }
            \\print sorted[0] other[0]
            \\
            ,
        },
    };
    for (inputs) |case| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = case.before });
        for (0..2) |_| {
            const fixed = try std.process.run(arena, testing.io, .{
                .argv = &.{ tool, "lint", "--fix", "--only", case.rules, "main.xsh" },
                .cwd = .{ .dir = tmp.dir },
            });
            try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, fixed.term);
            try testing.expectEqualStrings(case.after, try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096)));
        }
    }

    const unchanged = "proc stop() [] { abort(1) }\nlet nested = abort(4)\nabort(2, force: true)\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = unchanged });
    const refused = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "check.removed-abort", "main.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 2 }, refused.term);
    try testing.expectEqual(1, std.mem.count(u8, refused.stderr, "err[check.effect-violation]"));
    try testing.expectEqual(2, std.mem.count(u8, refused.stderr, "err[check.removed-abort]"));
    try testing.expectEqualStrings(unchanged, try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096)));
}

test "selected fixes tolerate existing errors and roll back newly invalid callers" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "selected.xsh", .data = "let value: Int = 1\nprint value\n" });
    const fixed = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.needless-annotation", "selected.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, fixed.term);
    try testing.expect(std.mem.indexOf(u8, fixed.stderr, "check.bare-print-ident") == null);
    try testing.expectEqualStrings("let value = 1\nprint value\n", try tmp.dir.readFileAlloc(testing.io, "selected.xsh", arena, .limited(4096)));
    for ([_][]const u8{ "check.removed-abort", "check.removed-abort,lint.needless-annotation" }) |rules| {
        for ([_]struct { source: []const u8, code: []const u8 }{
            .{ .source = "proc stop() { abort(4) }\nproc call() [] { stop() }\ncall()\n", .code = "check.effect-violation" },
            .{ .source = "let nested = abort(4)\nabort(2, force: true)\n", .code = "check.removed-abort" },
        }) |case| {
            try tmp.dir.writeFile(testing.io, .{ .sub_path = "selected.xsh", .data = case.source });
            const rejected = try std.process.run(arena, testing.io, .{
                .argv = &.{ tool, "lint", "--fix", "--only", rules, "selected.xsh" },
                .cwd = .{ .dir = tmp.dir },
            });
            try testing.expectEqual(std.process.Child.Term{ .exited = 2 }, rejected.term);
            try testing.expect(std.mem.indexOf(u8, rejected.stderr, case.code) != null);
            try testing.expectEqualStrings(case.source, try tmp.dir.readFileAlloc(testing.io, "selected.xsh", arena, .limited(4096)));
        }
    }
}

test "imported sort keys preserve stable ordering and checked call failures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const keys =
        \\##! Sort keys.
        \\## Fold case.
        \\export pure fold(value: Str) -> Str { value.lower() }
        \\## Join two words.
        \\export pure two(value: Str, other: Str) -> Str { value + other }
        \\## Numeric identity.
        \\export pure number(value: Int) -> Int { value }
        \\## Print the word.
        \\export proc loud(value: Str) [io] -> Str { print $value; value }
        \\## Fail on an empty word.
        \\export pure ratio(value: Str) -> Int { 1 / value.byte_len() }
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "keys.xsh", .data = keys });
    const success =
        \\pure ordered(known: List[Str]) -> List[Str] {
        \\  known |> sort-by(words.fold) |> collect()
        \\}
        \\let known = ["b", "a", "A", "C"]
        \\print (ordered(known).join(","))
        \\let reverse = known |> sort-by(block: words.fold, desc: true) |> collect()
        \\print (reverse.join(","))
        \\
    ;
    for ([_]struct { source: []const u8, status: u8, reason: []const u8 }{
        .{ .source = success, .status = 0, .reason = "" },
        .{ .source = "let sorted = [\"b\"] |> sort-by(words.two)", .status = 2, .reason = "check.arity" },
        .{ .source = "let sorted = [\"b\"] |> sort-by(words.number)", .status = 2, .reason = "check.type-mismatch" },
        .{ .source = "pure ordered(xs: List[Str]) -> List[Str] { xs |> sort-by(words.loud) |> collect() }", .status = 2, .reason = "check.pure-effect" },
        .{ .source = "let sorted = [\"b\", \"\"] |> sort-by(words.ratio) |> collect()", .status = 3, .reason = "division by zero" },
    }) |case| {
        const text = try std.mem.concat(arena, u8, &.{ "use keys as words\n", case.source, "\n" });
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = text });
        const ran = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "main.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = case.status }, ran.term);
        if (case.status == 0) {
            try testing.expectEqualStrings("a,A,b,C\nC,b,a,A\n", ran.stdout);
        } else {
            try testing.expectEqualStrings("", ran.stdout);
            try testing.expect(std.mem.indexOf(u8, ran.stderr, case.reason) != null);
        }
    }
}

test "sort-by rejects conflicting named and positional stage arguments" {
    const prefix = "pure inc(x: Int) -> Int { x + 1 }\nlet sorted = [2, 1] |> sort-by";
    inline for (.{
        "(inc, block: inc)",
        "(block: inc, block: inc)",
        "(desc: true, desc: false, block: inc)",
        "(block: inc) { |n| inc(n) }",
    }) |arguments| {
        var state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer state.deinit();
        const checked = try zxsh.prepare(state.allocator(), "t.xsh", prefix ++ arguments ++ "\n", .check);
        try testing.expect(checked == .rejected);
        try testing.expectEqualStrings("check.stream-callable", checked.rejected.diagnostics[0].code);
    }
}

test "path scope lints preserve result tails and refuse unsafe cleanup and no-clobber publication" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const rules = "lint.prefer-atomically-replace,lint.prefer-tempdir,lint.atomically-never-replaces";
    const source =
        \\proc publish(out: Path) [fs, error] {
        \\  let tmp = fp"{out}.part"
        \\  tmp.remove()?
        \\  defer tmp.remove()?
        \\
        \\  tmp.write("value")
        \\  tmp.rename(to: out, overwrite: true)?
        \\}
        \\proc sibling(root: Path) [fs, error] {
        \\  let out = fp"{root}/out"
        \\  let tmp = fp"{out.parent}/.stage"
        \\  tmp.remove()
        \\  defer tmp.remove()
        \\  tmp.write("value")
        \\  tmp.rename(to: out, overwrite: true)
        \\}
        \\proc stage(root: Path) [fs, error] -> Result[Str] {
        \\  let dir = fp"{root}/work"
        \\  dir.remove()?
        \\  dir.mkdir()?
        \\  defer dir.remove()?
        \\  fp"{dir}/value".read_text()?
        \\}
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = source });
    const argv: []const []const u8 = &.{ tool, "lint", "--only", rules, "--fix", "main.xsh" };
    const fixed = try std.process.run(arena, testing.io, .{ .argv = argv, .cwd = .{ .dir = tmp.dir } });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, fixed.term);
    try testing.expectEqualStrings(
        \\proc publish(out: Path) [fs, error] {
        \\  atomically replace out as tmp {
        \\    tmp.write("value")
        \\  }
        \\}
        \\proc sibling(root: Path) [fs, error] {
        \\  let out = fp"{root}/out"
        \\  atomically replace out as tmp {
        \\    tmp.write("value")
        \\  }
        \\}
        \\proc stage(root: Path) [fs, error] -> Result[Str] {
        \\  tempdir dir at fp"{root}/work" {
        \\    fp"{dir}/value".read_text()?
        \\  }
        \\}
        \\
    , try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096)));

    const unchanged =
        \\proc guarded(out: Path, ready: Bool) [fs, error] {
        \\  atomically replace out as tmp {
        \\    tmp.write("data")
        \\    return unless ready
        \\  }
        \\  atomically replace out as tmp {
        \\    return
        \\  }
        \\}
        \\proc publish(out: Path) [fs, error] {
        \\  let tmp = fp"{out}.part"
        \\  tmp.remove()
        \\  tmp.write("value")
        \\  tmp.rename(to: out, overwrite: true)?
        \\}
        \\proc exclusive(out: Path) [fs, error] {
        \\  let tmp = fp"{out}.part"
        \\  tmp.remove()
        \\  defer tmp.remove()
        \\  tmp.write("value")
        \\  tmp.rename(to: out, overwrite: false)?
        \\}
        \\proc different(out: Path) [fs, error] {
        \\  let tmp = fp"{out}/other/stage"
        \\  tmp.remove()
        \\  defer tmp.remove()
        \\  tmp.write("value")
        \\  tmp.rename(to: out, overwrite: true)?
        \\}
        \\proc stage(dir: Path) [fs, error] {
        \\  dir.remove()
        \\  dir.mkdir()
        \\  defer dir.remove()
        \\}
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = unchanged });
    const refused = try std.process.run(arena, testing.io, .{ .argv = argv, .cwd = .{ .dir = tmp.dir } });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, refused.term);
    try testing.expectEqual(2, std.mem.count(u8, refused.stderr, "warn[lint.prefer-atomically-replace]"));
    try testing.expectEqual(1, std.mem.count(u8, refused.stderr, "warn[lint.atomically-never-replaces]"));
    try testing.expectEqual(1, std.mem.count(u8, refused.stderr, "warn[lint.prefer-tempdir]"));
    try testing.expect(std.mem.indexOf(u8, refused.stderr, "two adjacent statements") != null);
    try testing.expectEqualStrings(unchanged, try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096)));
}

test "redundant import aliases keep trailing comments and other bindings" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    try tmp.dir.createDir(testing.io, "checks", .default_dir);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "checks/disk.xsh", .data = "##! Test.\n## Threshold.\nexport pure threshold() -> Int { 90 }\n" });
    const tail = "  # keep\nuse checks.disk as usage\n\nprint ${disk.threshold()} ${usage.threshold()}\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = "use checks.disk \tas\tdisk" ++ tail });
    const before = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.redundant-use-alias", "main.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, before.term);
    try testing.expectEqual(1, std.mem.count(u8, before.stderr, "warn[lint.redundant-use-alias]"));
    try testing.expect(std.mem.indexOf(u8, before.stderr, "as usage") == null);
    const fixed = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.redundant-use-alias", "main.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, fixed.term);
    try testing.expectEqualStrings("use checks.disk" ++ tail, try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096)));
}

test "lint walks shared imports once with their own layout and rule selection" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    try tmp.dir.createDir(testing.io, "sub", .default_dir);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "xsht-config.ini", .data = "module_path = .\n[format]\nline-width = 120\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "sub/xsht-config.ini", .data = "[format]\nline-width = 40\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "sub/data.xsh", .data = "const spare = 7\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "sub/helper.xsh", .data =
        \\proc stage(root: Path) [fs, error] {
        \\  fs.symlink(root.parent(), "link-name")
        \\}
        \\
    });
    for ([_][]const u8{ "a.xsh", "b.xsh" }) |path| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = "use sub.helper\nuse sub.data\nprint 1\n" });
    }
    const all = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "a.xsh", "b.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, all.term);
    try testing.expectEqual(1, std.mem.count(u8, all.stderr, ".symlink(\n    to: root.parent(),\n  )"));
    const selected = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.unused-const", "a.xsh", "b.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, selected.term);
    try testing.expectEqual(1, std.mem.count(u8, selected.stderr, "warn[lint.unused-const]"));
    try testing.expect(std.mem.indexOf(u8, selected.stderr, "sub/data.xsh:1:") != null);
    try testing.expect(std.mem.indexOf(u8, selected.stderr, "symlink") == null);
}

test "lint fixes a dependency without counting new suggestions in the unchanged importer" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const cases = [_]struct { module: []const u8, entry: []const u8, fixed: []const u8 }{
        .{
            .module = "type Choice = Selected(Int) | Empty\n",
            .entry = "use choice as c\n",
            .fixed = "enum Choice {",
        },
        .{
            .module = "##! Choices.\n## Public choice.\nexport type Choice = Selected(Int) | Empty\n## Same identity.\nexport type Alias = Choice\n",
            .entry = "use choice as c\nlet item: c.Alias = c.Selected(7)\nmatch item { c.Selected(n) => print $n; c.Empty => print \"empty\" }\n",
            .fixed = "export enum Choice {",
        },
    };
    for (cases) |case| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "choice.xsh", .data = case.module });
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "entry.xsh", .data = case.entry });
        const result = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "lint", "--fix", "entry.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
        try testing.expectEqualStrings(case.entry, try tmp.dir.readFileAlloc(testing.io, "entry.xsh", arena, .limited(4096)));
        const module = try tmp.dir.readFileAlloc(testing.io, "choice.xsh", arena, .limited(4096));
        try testing.expect(std.mem.indexOf(u8, module, case.fixed) != null);
    }
}

test "constructor lints preserve typed callbacks, module aliases, field order and ambiguous arguments" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "kinds.xsh", .data =
        \\##! Kinds.
        \\## File kind.
        \\export enum Kind { File, Binary }
        \\## Entry.
        \\export type Entry = {name: Str, kind: Kind, count: Int = 0}
        \\
    });
    const header =
        \\use kinds as k
        \\
        \\type Scale = pure(n: Int) -> Int
        \\type Holder = {callback: Scale}
        \\type Pair = {left: Int, right: Int}
        \\type Maybe = {left: Int?, right: Str?}
        \\error Broken = Bad(kind: Str, message: Str)
        \\
        \\pure double(n: Int) -> Int { n * 2 }
        \\proc reject() -> Result[Unit, Broken] {
        \\
    ;
    const unchanged =
        \\let pair = Pair(left: 1, right: 2)
        \\let nullable = Maybe(left: 1, right: "b")
        \\let reordered = k.Entry(kind: .File, name: "b")
        \\let name = "c"
        \\let pun = k.Entry(name:, kind: .File)
        \\let inferred = k.Binary
        \\print holder.callback(4)
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data = header ++
        \\  return Err(Broken.Bad(kind: "broken", message: "no"))
        \\}
        \\
        \\let holder = Holder(callback: double)
        \\let entry = k.Entry(name: "a", kind: k.File)
        \\let entries: List[k.Entry] = [{name: "b", kind: k.Binary, count: 1}]
        \\print (entry.kind == k.File)
        \\
    ++ unchanged });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const rules = "lint.prefer-positional-constructor,lint.prefer-inferred-variant";
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", rules, "main.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    const fixed = try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096));
    try testing.expectEqualStrings(header ++
        \\  return Err(.Bad(kind: "broken", message: "no"))
        \\}
        \\
        \\let holder = Holder(double)
        \\let entry = k.Entry("a", .File)
        \\let entries: List[k.Entry] = [{name: "b", kind: .Binary, count: 1}]
        \\print (entry.kind == .File)
        \\
    ++ unchanged, fixed);
    const second = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", rules, "main.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, second.term);

    const declined =
        \\use kinds as k
        \\let entry = k.Entry(
        \\  name: "test", # preserve
        \\  kind: .Binary,
        \\)
        \\let entries = [entry]
        \\let rebuilt = entries |> map { |entry| k.Entry(entry.name, k.File) }
        \\let untyped = k.Binary
        \\let any: Any = k.File
        \\print (rebuilt.len())
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "decline.xsh", .data = declined });
    const refusal = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", rules, "decline.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, refusal.term);
    try testing.expectEqual(1, std.mem.count(u8, refusal.stderr, "warn[lint.prefer-positional-constructor]"));
    try testing.expectEqual(0, std.mem.count(u8, refusal.stderr, "warn[lint.prefer-inferred-variant]"));
    try testing.expectEqualStrings(declined, try tmp.dir.readFileAlloc(testing.io, "decline.xsh", arena, .limited(4096)));

    const comparison = "use kinds as k\nlet both = k.Binary == k.File\nprint $both\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "comparison.xsh", .data = comparison });
    const dual = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", rules, "comparison.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, dual.term);
    try testing.expectEqual(2, std.mem.count(u8, dual.stderr, "warn[lint.prefer-inferred-variant]"));
    try testing.expectEqual(2, std.mem.count(u8, dual.stderr, "help: select the variant from the expected type"));
    try testing.expectEqualStrings(comparison, try tmp.dir.readFileAlloc(testing.io, "comparison.xsh", arena, .limited(4096)));
    const combined = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", rules, "comparison.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 2 }, combined.term);
    try testing.expect(std.mem.indexOf(u8, combined.stderr, "err[check.inferred-variant]") != null);
    try testing.expect(std.mem.indexOf(u8, combined.stderr, "comparison.xsh:2:12") != null);
    try testing.expectEqualStrings(comparison, try tmp.dir.readFileAlloc(testing.io, "comparison.xsh", arena, .limited(4096)));
}

test "a list comprehension takes precedence unless collect is selected alone" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "loop.xsh", .data =
        \\proc build(items: List[Int]) -> List[Int] {
        \\  var kept: List[Int] = []
        \\  for item in items {
        \\    kept = kept.push(item + 1)
        \\  }
        \\  kept
        \\}
        \\
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const collect = "lint.prefer-collect";
    const comp = "lint.prefer-list-comp";
    for ([_][]const u8{ "", collect ++ "," ++ comp, collect }, 0..) |selection, i| {
        const args: []const []const u8 = if (selection.len == 0) &.{ tool, "lint", "loop.xsh" } else &.{ tool, "lint", "--only", selection, "loop.xsh" };
        const report = try std.process.run(arena, testing.io, .{ .argv = args, .cwd = .{ .dir = tmp.dir } });
        try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, report.term);
        try testing.expectEqual(@as(usize, @intFromBool(i == 2)), std.mem.count(u8, report.stderr, "warn[" ++ collect ++ "]"));
        try testing.expectEqual(@as(usize, @intFromBool(i != 2)), std.mem.count(u8, report.stderr, "warn[" ++ comp ++ "]"));
    }
}

test "lint fixes narrowed bindings, list reads, emptiness and typed sizes without changing inferred products" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "case.xsh", .data =
        \\enum Mode { Fast, Slow }
        \\
        \\pure last(items: List[Int], fallback: Int?) -> Int {
        \\  return 0 when fallback == null
        \\  let value = fallback
        \\  if !(items.len() > 0) {
        \\    return value
        \\  }
        \\
        \\  items[items.len() - 1]
        \\}
        \\
        \\pure fast(mode: Mode?) -> Bool {
        \\  guard mode != null else {
        \\    # absent
        \\    return false
        \\  }
        \\  let choice: Mode = mode
        \\  match choice {
        \\    Fast => true
        \\    Slow => false
        \\  }
        \\}
        \\
        \\let size: UInt = 2 * 1024 * 1024
        \\let chunk = 4 * 1024
        \\assert size > (8 * 1024)
        \\assert last([1], chunk) == 1
        \\
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const rules = "lint.prefer-optional-binding,lint.prefer-negative-index,lint.prefer-is-empty,lint.prefer-size-literal";
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", rules, "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    const fixed = try tmp.dir.readFileAlloc(testing.io, "case.xsh", arena, .limited(4096));
    try testing.expectEqualStrings(
        \\enum Mode { Fast, Slow }
        \\
        \\pure last(items: List[Int], fallback: Int?) -> Int {
        \\  guard let value = fallback else {
        \\    return 0
        \\  }
        \\  if items.is_empty() {
        \\    return value
        \\  }
        \\
        \\  items[-1]
        \\}
        \\
        \\pure fast(mode: Mode?) -> Bool {
        \\  guard let choice = mode else {
        \\    # absent
        \\    return false
        \\  }
        \\  match choice {
        \\    Fast => true
        \\    Slow => false
        \\  }
        \\}
        \\
        \\let size: UInt = 2MiB
        \\let chunk = 4 * 1024
        \\assert size > 8KiB
        \\assert last([1], chunk) == 1
        \\
    , fixed);
    const formatted = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "fmt", "--check", "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, formatted.term);
    const remaining = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", rules, "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, remaining.term);
    try testing.expectEqual(1, std.mem.count(u8, remaining.stderr, "warn[lint."));
    try testing.expect(std.mem.indexOf(u8, remaining.stderr, "warn[lint.prefer-size-literal]") != null);
}

test "lint retains comments, writes, distinct list paths, dynamic offsets and non-size products" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const source =
        \\proc check(a: List[Int], b: List[Int], n: Int, fallback: Int?) -> Int {
        \\  return 0 when fallback == null # manual
        \\  let value = fallback
        \\  var copy = a
        \\  copy[copy.len() - 1] = b[a.len() - 1]
        \\  let another = a[a.len() - n]
        \\  if a.len() == 1 {
        \\    return n
        \\  }
        \\  let size = 2 * 3 * 1024
        \\  let ignored = n * (4 * 1024)
        \\  for i in range(2 * 1024) {
        \\    print $i
        \\  }
        \\  size + value + another + ignored
        \\}
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "case.xsh", .data = source });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const rules = "lint.prefer-optional-binding,lint.prefer-negative-index,lint.prefer-is-empty,lint.prefer-size-literal";
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", rules, "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, result.term);
    try testing.expectEqual(1, std.mem.count(u8, result.stderr, "warn[lint."));
    try testing.expect(std.mem.indexOf(u8, result.stderr, "needs a manual rewrite") != null);
    try testing.expectEqualStrings(source, try tmp.dir.readFileAlloc(testing.io, "case.xsh", arena, .limited(4096)));
}

test "lint rewrites only direct line reads and provably nonempty writes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const header = "proc save(out: Path, names: List[Str]) [fs, error] {\n";
    const unchanged =
        \\  out.write(names.join("\n") + "\n")?
        \\  print (out.read_text()?.trim().lines().len())
        \\  for line in out.read_text()?.lines() { print $line }
        \\}
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "case.xsh", .data = header ++
        \\  out.write(["header", @names].join("\n") + "\n")?
        \\  print (out.read_text()?.lines().len())
        \\
    ++ unchanged });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-read-lines,lint.prefer-file-lines,lint.prefer-write-lines", "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    const fixed = try tmp.dir.readFileAlloc(testing.io, "case.xsh", arena, .limited(4096));
    try testing.expectEqualStrings(header ++
        \\  out.write_lines(["header", @names])?
        \\  print (out.read_lines()?.len())
        \\
    ++ unchanged, fixed);
    const remaining = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.prefer-read-lines,lint.prefer-file-lines,lint.prefer-write-lines", "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, remaining.term);
    try testing.expectEqual(1, std.mem.count(u8, remaining.stderr, "warn[lint.prefer-file-lines]"));
    try testing.expectEqual(0, std.mem.count(u8, remaining.stderr, "warn[lint.prefer-read-lines]"));
    try testing.expect(std.mem.indexOf(u8, remaining.stderr, "an empty list") != null);
}

test "removed fs function edits preserve nested operands and escaped paths" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "case.xsh", .data =
        \\let log = p"log"
        \\fs.write("out\tfile", (fs.read_text(log) ?? "") + "x")?
        \\
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "check.removed-fs-function", "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    const fixed = try tmp.dir.readFileAlloc(testing.io, "case.xsh", arena, .limited(4096));
    try testing.expectEqualStrings(
        \\let log = p"log"
        \\p"out\tfile".write((log.read_text() ?? "") + "x")?
        \\
    , fixed);
}

test "lint selects positional constructor and public Result edits independently" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const declaration = "export type Outcome = {detail: Result[Int]}\n";
    const helper =
        \\error ProofError = Failed(kind: Str, message: Str)
        \\proc refuse(kind: Str) -> Result[Unit, ProofError] {
        \\  return Err(ProofError.Failed(
    ;
    const original = declaration ++ helper ++ "kind, \"missing\"))\n}\n";
    const named = helper ++ "kind:, message: \"missing\"))\n}\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "proof.xsh", .data = original });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    for ([_][]const u8{ "lint.positional-error-arguments", "lint.public-result-error" }, [_][]const u8{
        declaration ++ named,
        "export type Outcome = {detail: Result[Int, Error]}\n" ++ named,
    }) |rule, expected| {
        const result = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "lint", "--fix", "--only", rule, "proof.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        if (result.term != .exited or result.term.exited != 0) std.debug.print("{s}", .{result.stderr});
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
        try testing.expectEqualStrings(expected, try tmp.dir.readFileAlloc(testing.io, "proof.xsh", arena, .limited(4096)));
    }
}

test "ordinary lint fixes prefer the original scalar and simplify other conversions" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "numbers.xsh", .data =
        \\proc work(count: Int, text: Str) {
        \\  let x = f"{count}".parse_int()?
        \\  let y = text.parse_int()?
        \\  print $x $y
        \\}
        \\
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "numbers.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expectEqualStrings(
        \\proc work(count: Int, text: Str) {
        \\  let x = count
        \\  let y = text as Int
        \\  print $x $y
        \\}
        \\
    , try tmp.dir.readFileAlloc(testing.io, "numbers.xsh", arena, .limited(4096)));
}

test "lint fix converges cascade fixes in one invocation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "case.xsh", .data = "type Config = {name: Str, enabled: Bool = true}\n\nproc observed_default() -> Bool {\n  print observed\n  return true\n}\n\nlet observed: Config = {name: \"observed\", enabled: observed_default()}\nprint $observed.name\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const first = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (first.term != .exited or first.term.exited != 0) std.debug.print("{s}", .{first.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, first.term);
    const fixed = try tmp.dir.readFileAlloc(testing.io, "case.xsh", arena, .limited(16 * 1024));
    try testing.expect(std.mem.indexOf(u8, fixed, "{name: \"observed\"") == null);
    const second = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "case.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (second.term != .exited or second.term.exited != 0) std.debug.print("{s}", .{second.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, second.term);
    const repeated = try tmp.dir.readFileAlloc(testing.io, "case.xsh", arena, .limited(16 * 1024));
    try testing.expectEqualStrings(fixed, repeated);
}

test "run argv lint preserves nonzero status and leaves other plans intact" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const shell = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const header = "proc launch(argv: List[Str]) [process, error] -> Result[Status, ProcessError] {\n";
    const tail =
        \\  Ok(status)
        \\}
        \\let status = launch(["sh", "-c", "exit 4"])?
        \\print f"{status.exited_with(4)}"
        \\
    ;
    const returns = "proc forward(words: List[Str]) [process, error] -> Result[Status, ProcessError] {\n";
    const source = returns ++ "  return process.run(process.command_argv(words[0], words))?\n}\n" ++ header ++
        "  var status: Status = process.run(process.command_argv(argv[0], argv))?\n" ++
        "  status = process.run(process.command_argv(argv[0], argv))?\n" ++ tail;
    const expected = returns ++ "  return run.status @words ?\n}\n" ++ header ++
        "  var status: Status = run.status @argv ?\n" ++
        "  status = run.status @argv ?\n" ++ tail;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "launch.xsh", .data = source });
    const fix: std.process.RunOptions = .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-run-argv", "launch.xsh" },
        .cwd = .{ .dir = tmp.dir },
    };
    for (0..2) |_| {
        const ran = try std.process.run(arena, testing.io, .{
            .argv = &.{ shell, "launch.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, ran.term);
        try testing.expectEqualStrings("true\n", ran.stdout);
        const fixed = try std.process.run(arena, testing.io, fix);
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, fixed.term);
        try testing.expectEqualStrings(expected, try tmp.dir.readFileAlloc(testing.io, "launch.xsh", arena, .limited(4096)));
    }
    const keep = header ++
        \\  let other = ["true"]
        \\  let busy = process.run(process.command_argv("busybox", argv))?
        \\  let alt = process.run(process.command_argv(argv[1], argv))?
        \\  let cwd = process.run(process.command_argv(argv[0], argv, p"/"))?
        \\  let named = process.run(process.command_argv(argv[0], argv, cwd: p"/"))?
        \\  let labelled = process.run(process.command_argv(target: argv[0], argv: argv))?
        \\  let different = process.run(process.command_argv(other[0], argv))?
        \\  let value = process.run(process.command_argv(argv[0], argv))
        \\  let keep = process.run(process.command_argv(argv[0], argv))? # keep
        \\  let split = process.run(
        \\    process.command_argv(argv[0], argv))?
        \\  let items = [process.run(process.command_argv(argv[0], argv))?]
        \\  Ok(process.run(process.command_argv(argv[0], argv))?)
        \\}
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "launch.xsh", .data = keep });
    const warned = try std.process.run(arena, testing.io, fix);
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, warned.term);
    try testing.expectEqual(4, std.mem.count(u8, warned.stderr, "warn[lint.prefer-run-argv]"));
    try testing.expectEqual(4, std.mem.count(u8, warned.stderr, "bind the status first"));
    try testing.expectEqualStrings(keep, try tmp.dir.readFileAlloc(testing.io, "launch.xsh", arena, .limited(4096)));
}

test "value pipelines keep whole calls, input order and propagation" {
    const header =
        \\pure inc(n: Int) -> Int { n + 1 }
        \\pure combine(left: Int, right: Int) -> Int { left + right }
        \\proc read() -> Result[Int] { 1 }
        \\proc stage(n: Int) -> Result[Int] { n + 1 }
        \\
    ;
    const source = header ++
        \\pure make(n: Int) -> Int {
        \\  let a = inc(n)
        \\  return combine(n, a)
        \\}
        \\let start = 3
        \\let safe = combine(start, inc(0))
        \\let other = inc(1)
        \\let named = combine(2, right: other)
        \\let temp = inc(1)
        \\let result = combine(inc(2), temp)
        \\let direct = stage(read()?)?
        \\
    ;
    const expected = header ++
        \\pure make(n: Int) -> Int {
        \\  return inc(n) |> combine(n, _)
        \\}
        \\let start = 3
        \\let safe = inc(0) |> combine(start, _)
        \\let named = inc(1) |> combine(2, right: _)
        \\let result = inc(1) |> combine(inc(2), _)
        \\let direct = read()? |> stage(_)?
        \\
    ;
    try expectPipelineFix(source, expected, 0);
}

test "value pipelines refuse methods, unstable arguments, imprecise types and retained references" {
    const source =
        \\pure inc(n: Int) -> Int { n + 1 }
        \\pure combine(left: Int, right: Int) -> Int { left + right }
        \\type Cell = {value: Int}
        \\pure makeCell() -> Cell { Cell(1) }
        \\pure readCell(cell: Cell) -> Int { cell.value }
        \\let record = readCell(makeCell())
        \\proc stage(root: Path) [fs, error] {
        \\  fs.symlink(root.parent(), "link")
        \\}
        \\var kept: List[Int] = []
        \\kept = kept.push(combine(1, 2))
        \\let added = kept.push(combine(2, 3))
        \\let nested_method = inc("hi".byte_len())
        \\let method_temp = "hi".byte_len()
        \\let next_method = inc(method_temp)
        \\let both = combine(inc(1), inc(2))
        \\let deep = 1 + combine(1, inc(2))
        \\var changing = 2
        \\let unstable = combine(changing, inc(3))
        \\let temp = inc(1)
        \\let used = combine(2, temp)
        \\let hold = {temp}
        \\let repeat = inc(2)
        \\let doubled = combine(repeat, repeat)
        \\let typed: Int = inc(3)
        \\let explicit = combine(typed, 2)
        \\let read_again = inc(4)
        \\let once = combine(1, read_again)
        \\let twice = f"{read_again}"
        \\let less = combine("hello".byte_len(), inc(2))
        \\let later = inc(2)
        \\let unseen = combine(later, later + 1)
        \\print $later
        \\
    ;
    try expectPipelineFix(source, source, 0);
}

test "value pipelines warn without deleting comments" {
    const source =
        \\pure inc(n: Int) -> Int { n + 1 }
        \\pure combine(left: Int, right: Int) -> Int { left + right }
        \\let carry = inc(1)
        \\# Keep this.
        \\let selected = combine(2, carry)
        \\let noted = combine(
        \\  3, # retain this
        \\  inc(3),
        \\)
        \\
    ;
    try expectPipelineFix(source, source, 2);
}

fn expectPipelineFix(source: []const u8, expected: []const u8, warnings: usize) !void {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "pipeline.xsh", .data = source });
    for (0..2) |_| {
        const fixed = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-value-pipeline", "pipeline.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = @intFromBool(warnings != 0) }, fixed.term);
        try testing.expectEqual(warnings, std.mem.count(u8, fixed.stderr, "warn[lint.prefer-value-pipeline]"));
        try testing.expectEqualStrings(expected, try tmp.dir.readFileAlloc(testing.io, "pipeline.xsh", arena, .limited(4096)));
    }
}

test "private proc return edits are opt-in and preserve imported records and expected types" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib.xsh", .data =
        \\##! Records.
        \\## Value.
        \\export type Entry = {value: Int}
        \\## Build a record.
        \\export pure make() -> Entry { Entry(value: 8080) }
        \\
    });
    const header =
        \\##! Controls.
        \\use lib
        \\## Public API.
        \\export proc keep() -> Result[Int, Error] { 1 }
        \\
        \\
    ;
    const tail =
        \\
        \\proc names() -> Result[List[Str]] { [] }
        \\
        \\proc main() -> Result[Unit] {
        \\  print ${port()?} ${names()?.len()}
        \\}
        \\
    ;
    const source = header ++
        \\proc one() -> Result[lib.Entry] { lib.make() }
        \\
        \\proc port() [error] -> Result[Int] { one()?.value }
        \\
    ++ tail;
    const expected = header ++
        \\proc one() { lib.make() }
        \\
        \\proc port() [error] { one()?.value }
        \\
    ++ tail;
    const enable = "[lint]\nprefer-inferred-proc-returns = true\n";
    const annotate = enable ++ "[check]\nannotate = returns\n";
    const rule = "lint.prefer-inferred-proc-return";
    for ([_][]const u8{ "", enable, annotate }, [_]usize{ 0, 2, 0 }) |config, count| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "xsht-config.ini", .data = config });
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "control.xsh", .data = source });
        const reported = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "lint", "control.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, reported.term);
        try testing.expectEqual(count, std.mem.count(u8, reported.stderr, "warn[" ++ rule ++ "]"));
        const fixed = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "lint", "--fix", "--only", rule, "control.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, fixed.term);
        const text = try tmp.dir.readFileAlloc(testing.io, "control.xsh", arena, .limited(4096));
        try testing.expectEqualStrings(if (std.mem.eql(u8, config, annotate)) source else expected, text);
    }
}

test "proc return lint verifies checked string methods with scalar and Result tails" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const calls = "let number = parsed(\"1\")?\nlet label = cleaned(\" x \")?\nassert number == 1\nassert label == \"x\"\n";
    const source = "proc parsed(text: Str) -> Result[Int] { text.parse_int() }\nproc cleaned(text: Str) -> Result[Str] { text.trim() }\n" ++ calls;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "methods.xsh", .data = source });
    const fixed = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-inferred-proc-return", "methods.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, fixed.term);
    const rewritten = try tmp.dir.readFileAlloc(testing.io, "methods.xsh", arena, .limited(4096));
    try testing.expectEqualStrings("proc parsed(text: Str) { text.parse_int() }\nproc cleaned(text: Str) { text.trim() }\n" ++ calls, rewritten);
    const status, const stderr = try execute(arena, try prepared(arena, rewritten));
    try testing.expectEqual(0, status);
    try testing.expectEqualStrings("", stderr);
}

test "lint inferred pure return requires a preserved checked contract" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const identity_source = "pure identity(value) -> Int { value }\n";
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "identity.xsh", .data = identity_source });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "annotated.xsh", .data = "pure identity(value: Int) -> Int { value }\nprint ${identity(1)}\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "recursive.xsh", .data = "pure factorial(n: Int) -> Int { if n <= 1 { 1 } else { n * factorial(n - 1) } }\nprint ${factorial(3)}\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "generic.xsh", .data = "pure fallback(value, fallback: Int) -> Int { let copy = value\n fallback }\nprint ${fallback(\"text\", 2)}\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib.xsh", .data = "##! helper library\n## Gives one.\nexport pure one() -> Int { 1 }\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "imported.xsh", .data = "use lib\npure f() -> Int { lib.one() }\nprint ${f()}\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const identity_lint = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.prefer-inferred-pure-return", "identity.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, identity_lint.term);
    try testing.expect(std.mem.indexOf(u8, identity_lint.stderr, "lint.prefer-inferred-pure-return") == null);
    const identity_fix = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-inferred-pure-return", "identity.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (identity_fix.term != .exited or identity_fix.term.exited != 0) std.debug.print("{s}", .{identity_fix.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, identity_fix.term);
    const identity_fixed = try tmp.dir.readFileAlloc(testing.io, "identity.xsh", arena, .limited(16 * 1024));
    try testing.expectEqualStrings(identity_source, identity_fixed);
    const annotated_fix = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-inferred-pure-return", "annotated.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (annotated_fix.term != .exited or annotated_fix.term.exited != 0) std.debug.print("{s}", .{annotated_fix.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, annotated_fix.term);
    const annotated_fixed = try tmp.dir.readFileAlloc(testing.io, "annotated.xsh", arena, .limited(16 * 1024));
    try testing.expect(std.mem.indexOf(u8, annotated_fixed, "pure identity(value: Int) { value }") != null);
    const recursive_fix = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-inferred-pure-return", "recursive.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (recursive_fix.term != .exited or recursive_fix.term.exited != 0) std.debug.print("{s}", .{recursive_fix.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, recursive_fix.term);
    const recursive_fixed = try tmp.dir.readFileAlloc(testing.io, "recursive.xsh", arena, .limited(16 * 1024));
    try testing.expect(std.mem.indexOf(u8, recursive_fixed, "pure factorial(n: Int) { if n <= 1") != null);
    const generic_fix = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-inferred-pure-return", "generic.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (generic_fix.term != .exited or generic_fix.term.exited != 0) std.debug.print("{s}", .{generic_fix.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, generic_fix.term);
    const generic_fixed = try tmp.dir.readFileAlloc(testing.io, "generic.xsh", arena, .limited(16 * 1024));
    try testing.expect(std.mem.indexOf(u8, generic_fixed, "pure fallback(value, fallback: Int) { let copy = value") != null);
    const imported_fix = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-inferred-pure-return", "imported.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (imported_fix.term != .exited or imported_fix.term.exited != 0) std.debug.print("{s}", .{imported_fix.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, imported_fix.term);
    const imported_fixed = try tmp.dir.readFileAlloc(testing.io, "imported.xsh", arena, .limited(16 * 1024));
    try testing.expect(std.mem.indexOf(u8, imported_fixed, "pure f() { lib.one() }") != null);
}

test "directory lint fixes a shared module without applying root-only alias edits" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const helper =
        \\##! Relay helpers.
        \\pure accept(value: Int) -> Int { value }
        \\## Forward a value.
        \\export pure relay(value: Int) -> Int { accept(value: value) }
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "helper.xsh", .data = helper });
    for ([_][]const u8{ "a.xsh", "b.xsh" }) |path| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = "use helper\nprint ${helper.relay(1)}\n" });
    }
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    for ([_][]const u8{ ".", ".", "helper.xsh" }, 0..) |path, i| {
        const result = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "lint", "--fix", path },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
        const fixed = try tmp.dir.readFileAlloc(testing.io, "helper.xsh", arena, .limited(4096));
        try testing.expect(std.mem.indexOf(u8, fixed, if (i == 2) "export let relay = accept" else "accept(value:)") != null);
    }
}

test "error lint separates declarations and shorthand calls across imports" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "helper.xsh", .data =
        \\##! Error descriptions.
        \\error Problem = Missing(message: Str)
        \\## Describe a failure.
        \\export pure text() -> Str { Problem.Missing("other").message }
        \\
    });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.xsh", .data =
        \\use helper
        \\error Problem = Missing(message: Str)
        \\proc reject(message: Str) -> Result[Unit, Problem] {
        \\  Err(.Missing(message:))
        \\}
        \\print helper.text()
        \\
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-implicit-message", "main.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    for ([_][]const u8{ "main.xsh", "helper.xsh" }) |path| {
        const fixed = try tmp.dir.readFileAlloc(testing.io, path, arena, .limited(4096));
        try testing.expect(std.mem.indexOf(u8, fixed, "error Problem = Missing\n") != null);
    }
    const main = try tmp.dir.readFileAlloc(testing.io, "main.xsh", arena, .limited(4096));
    try testing.expect(std.mem.indexOf(u8, main, "Err(.Missing(message))") != null);
}

test "lint leaves inferred CLI parameter types alone" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "cli.xsh", .data = "cli main(name = \"world\") [io] {\n  print $name\n}\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "cli.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "lint.default-param-type") == null);
}

test "lint reports propagated conversions and leaves recovered parses alone" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "parse.xsh", .data = "let text = \"13\"\nprint (text.parse_int()?) (text.parse_int() ?? 0)\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.prefer-as-conversion", "parse.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, result.term);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, result.stderr, "warn[lint.prefer-as-conversion]"));
}

test "lint and fmt keep only required conversion parentheses" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const original =
        \\let field = "4"
        \\let a = (field)   as   Int
        \\let b = -(field as Int)
        \\let c = (field as Int) * 2
        \\let d = (field as Int).float()
        \\let e = (field as Int) as UInt
        \\let f = try { (field as Int) }
        \\print $a $b $c $d $e ${f ?? 0}
        \\
        \\pure width(text: Str) -> Result[Int] {
        \\  (text as Int)
        \\}
        \\
    ;
    const expected =
        \\let field = "4"
        \\let a = field as Int
        \\let b = -(field as Int)
        \\let c = field as Int * 2
        \\let d = (field as Int).float()
        \\let e = field as Int as UInt
        \\let f = try { field as Int }
        \\print $a $b $c $d $e ${f ?? 0}
        \\
        \\pure width(text: Str) -> Result[Int] {
        \\  text as Int
        \\}
        \\
    ;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "as.xsh", .data = original });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "check.redundant-parens", "as.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (result.term != .exited or result.term.exited != 0) std.debug.print("{s}", .{result.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    const formatted = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "fmt", "as.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    if (formatted.term != .exited or formatted.term.exited != 0) std.debug.print("{s}", .{formatted.stderr});
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, formatted.term);
    try testing.expectEqualStrings(expected, try tmp.dir.readFileAlloc(testing.io, "as.xsh", arena, .limited(4096)));
}

test "with else is named as unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", "with item = Ok(1) { print $item } else { print 0 }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code),
    }
}

test "an escaping lock and a discarded lock unwind under allocation failure" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const source = try std.fmt.allocPrint(arena,
        \\proc locks() [fs, error] -> Result[List[FsLock]] {{
        \\  let discarded = fs.lock(p"{s}/discarded", nonblocking: true)?
        \\  [fs.lock(p"{s}/kept", nonblocking: true)?]
        \\}}
        \\let held = locks()?
        \\assert fs.lock(p"{s}/kept", nonblocking: true) is Err(_)
        \\assert fs.lock(p"{s}/discarded", nonblocking: true) is Ok(_)
        \\fs.unlock(held[0])?
    , .{ root, root, root, root });
    const program = try zxsh.prepare(arena, "t.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "managed with results use each generic instantiation's value type" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try runCounted(state.allocator(),
        \\proc managed(parent: Path, value) [fs, error] {
        \\  with root = fs.tempdir_in(parent)? {
        \\    {path: root.host_path()?, value: value}
        \\  }?
        \\}
        \\tempdir parent {
        \\  let number = managed(parent, 7)?
        \\  let text = managed(parent, "seven")?
        \\  assert number.value == 7 and !number.path.exists()?
        \\  assert text.value == "seven" and !text.path.exists()?
        \\}
    , &.{});
    try testing.expectEqualStrings("", result.stderr);
    try testing.expectEqual(@as(u8, 0), result.status);
}

test "multiple with bindings enter left to right and close their resources" {
    const allocator = testing.allocator;
    var state: std.heap.ArenaAllocator = .init(allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\let root = fs.open_root(p".")?
        \\with held = root, inner = held.open_root(p".")? {
        \\  assert inner.exists(p".")?
        \\}
        \\assert root.exists(p".") is Err(_)
    ;
    const program = try zxsh.prepare(arena, "t.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(allocator, runUnderAllocator, .{ program, 0 });
}

test "opaque stream delegation requires the error effect" {
    const source = "stream parent(rows: Stream[Int]) [] -> Stream[Int] { yield @rows }\n";
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try zxsh.prepare(arena_state.allocator(), "t.xsh", source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("check.effect-violation", r.diagnostics[0].code);
            try testing.expectEqualStrings("`?` requires the `error` effect", r.diagnostics[0].message);
        },
    }
}

test "script path falls back when the host has no script operand" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source = "print ${(process.script_path() ?? p\"fallback\").basename()}\n";
    const program = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("fallback\n", out.written());
    try testing.expectEqualStrings("", err.written());
}

test "relative path name basename and strip_prefix" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source = "let r: RelPath = \"a/b.txt\"\nprint ${r.basename()}\nprint ${r.name()}\nprint ${r.strip_prefix(\"a\") ?? p\"none\"}\n";
    const program = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("b.txt\nb.txt\nb.txt\n", out.written());
    try testing.expectEqualStrings("", err.written());
}

test "result match arm accepts an else-if chain" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\proc f(flag: Bool) [fs] -> Str {
        \\  match fs.stat(p"nope") {
        \\    Ok(m) => "ok"
        \\    Err(e) => if flag { "a" } else if flag { "b" } else { "c" }
        \\  }
        \\}
        \\print ${f(true)}
        \\print ${f(false)}
        \\
    ;
    const program = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("a\nc\n", out.written());
    try testing.expectEqualStrings("", err.written());
}

test "alternative enum patterns bind the same payload name" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\enum Tok { TokWord(Str), TokCall(Str), TokNum(Int) }
        \\pure f(t: Tok) -> Str { match t { TokWord(w) | TokCall(w) => w; else => "" } }
        \\print ${f(TokWord("a"))}
        \\print ${f(TokCall("b"))}
        \\print ${f(TokNum(3))}
        \\
    ;
    const program = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("a\nb\n\n", out.written());
    try testing.expectEqualStrings("", err.written());
    try expectDiagnostic(arena, "enum Tok { TokWord(Str), TokNum(Int) }\npure f(t: Tok) -> Str { match t { TokWord(w) | TokNum(w) => \"x\"; else => \"\" } }\n", "check.pattern-alternative-binding");
}

test "union with an enum member matches by type pattern" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\enum Scalar { Empty, Numeric(Float), String(Str) }
        \\type RecordField = Union[Str, Scalar]
        \\pure f(fields: List[RecordField]) -> Result[Str] {
        \\  let pieces = collect {
        \\    for field in fields {
        \\      match field {
        \\        text is Str => yield text
        \\        value is Scalar => yield "scalar"
        \\      }
        \\    }
        \\  }
        \\  Ok(pieces.join(","))
        \\}
        \\print ${f([String("hi"), "plain"]) ?? "err"}
        \\
    ;
    const program = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("scalar,plain\n", out.written());
    try testing.expectEqualStrings("", err.written());
    try expectDiagnostic(arena, "type U = Union[Str, Int?]\n", "check.union-type");
}

test "result tests accept string bytes float negative and null literals" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\proc f() [env] -> Bool {
        \\  let v = env.get("TZ")
        \\  v is Ok("")
        \\}
        \\pure g() -> Bool {
        \\  let a: Result[Bytes, Error] = Ok(b"x")
        \\  let b: Result[Float, Error] = Ok(1.5)
        \\  let c: Result[Int, Error] = Ok(-3)
        \\  let d: Result[Int?, Error] = Ok(null)
        \\  let r1 = a is Ok(b"x")
        \\  let r2 = b is Ok(1.5)
        \\  let r3 = c is Ok(-3)
        \\  let r4 = d is Ok(null)
        \\  r1 and r2 and r3 and r4
        \\}
        \\print ${f()}
        \\print ${g()}
        \\
    ;
    const program = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("false\ntrue\n", out.written());
    try testing.expectEqualStrings("", err.written());
}

test "result test accepts a qualified error variant pattern" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\error Failure = Missing(detail: Str) | Busy
        \\pure fail() -> Result[Int, Failure] { return Err(Failure.Missing(detail: "typed")) }
        \\pure fail_broad() -> Result[Int, Error] { return Err(Failure.Missing(detail: "broad")) }
        \\print ${fail() is Err(Failure.Missing)}
        \\print ${fail() is Err(Failure.Busy)}
        \\print ${fail_broad() is Err(Failure.Missing)}
        \\print ${fail_broad() is Err(Failure.Busy)}
        \\
    ;
    const program = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("true\nfalse\ntrue\nfalse\n", out.written());
    try testing.expectEqualStrings("", err.written());
}

test "pattern test diagnostics for reserved unknown and ambiguous names" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectDiagnostic(arena, "let value: Any = 1\nlet matches = value is not Int\n", "parse.expected-pattern");
    try expectDiagnostic(arena, "let value = 1\nlet matches = value is unknown_name\n", "check.unknown-type");
    try expectDiagnostic(arena, "type NotFound = Int\npure value() -> Any { 1 }\nlet matches = value() is NotFound\n", "check.pattern-test-ambiguous");
}

test "unknown error facets in match arms name the nearest known facet" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectDiagnostic(arena, "match p\"missing.log\".read_text() {\n  Ok(_) => print \"ok\"\n  Err(is NotFoud) => print \"caught\"\n  Err(error) => print ${error.message}\n}\n", "check.pattern-constructor");
    try expectDiagnostic(arena, "error StoreError = Gone(message: Str) : Vanished\npure describe(failure: StoreError) -> Str {\n  match failure {\n    is Vanishd => return \"gone\"\n    else => return \"other\"\n  }\n}\n", "check.pattern-constructor");
    try expectDiagnostic(arena, "pure f(v: Error) -> Str {\n  match v {\n    is NotFoud => return \"gone\"\n    else => return \"other\"\n  }\n}\n", "check.pattern-constructor");
}

test "const initializers accept target-typed enum variants" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\enum Kind { File, Binary, Tree(Int) }
        \\type Entry = {path: Path, kind: Kind}
        \\const entries: List[Entry] = [Entry(p"a", .Binary), Entry(p"b", .Tree(2)), Entry(p"c", .File)]
        \\pure is_binary(entry: Entry) -> Bool { entry.kind == .Binary }
        \\pure is_tree(entry: Entry) -> Bool { match entry.kind { Tree(n) => n == 2; else => false } }
        \\print ${is_binary(entries[0])}
        \\print ${is_tree(entries[1])}
        \\print ${entries[2].kind == .File}
        \\
    ;
    const program = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("true\ntrue\ntrue\n", out.written());
    try testing.expectEqualStrings("", err.written());
}

fn expectPlainFailure(arena: std.mem.Allocator, comptime kind: []const u8) !void {
    const failed = try runCounted(arena, kind ++
        \\ parsed(s: Str) -> Int { s.parse_int()? }
        \\proc wrap() -> Result[Int] { defer { print cleanup }; Ok(parsed("bad")) }
        \\let caught = try { wrap() }
        \\assert caught is Err(_)
        \\print ${wrap() is Err(_)}
    , &.{});
    try testing.expectEqual(@as(u8, 3), failed.status);
    try testing.expectEqualStrings("cleanup\ncleanup\n", failed.stdout);
    try testing.expect(std.mem.startsWith(u8, failed.stderr, "err[runtime.error]: invalid integer"));
    const text = try runCounted(arena, kind ++
        \\ read(value: Result[Int, Str]) -> Int { value? }
        \\let caught = try { read(Err("private payload")) }
        \\if let Err(e) = caught { print $e.message }
        \\print ${read(Err("private payload"))}
    , &.{});
    try testing.expectEqual(@as(u8, 3), text.status);
    try testing.expectEqualStrings("stream stage failed with Str\n", text.stdout);
    try testing.expect(std.mem.startsWith(u8, text.stderr, "err[runtime.error]: stream stage failed with Str\n"));
}

test "a plain proc failure crosses Result callers until an explicit try" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    try expectPlainFailure(state.allocator(), "proc");
}

test "script path failure keeps the host call span across a plain proc return" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc f() -> Int {
        \\  let r = process.script_path()
        \\  let _ = r?
        \\  return 1
        \\}
        \\print (f())
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expect(std.mem.startsWith(u8, ran.stderr, "err[runtime.error]: this process was not started from a script\n  t.xsh:2:11\n"));
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "\nat t.xsh:3:11-3:13\n") != null);
}

test "the verifier rejects host calls without complete failure spans" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "let value = env.get(\"HOME\") ?? \"\"\nlet operand = process.script_path() ?? p\"fallback\"\n");
    {
        var changed = try Mutable.init(arena, program);
        changed.code[changed.find(0, .env_get)].span = @intCast(program.spans.len - 1);
        try expectRejected(arena, changed.program(), "bad env.get result");
    }
    {
        var changed = try Mutable.init(arena, program);
        changed.code[changed.find(0, .process_script_path)].span = @intCast(program.spans.len - 1);
        try expectRejected(arena, changed.program(), "bad process.script_path result");
    }
}

test "the verifier checks process wait_timeout and signal operand and payload shapes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena,
        \\type Pair = {a: Str, b: Int}
        \\let child = spawn run true ?
        \\let finished = process.wait_timeout([child], 1s)
        \\let named = process.signal("TERM")
        \\let other: Result[Pair, Error] = Ok({a: "x", b: 1})
        \\let maybe: Result[Pair?, Error] = Ok(null)
        \\
    );
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, program));
    const view: ir.types.View = .{ .descs = program.types };
    var record_result: ?ir.Type = null;
    var optional_result: ?ir.Type = null;
    for (0..program.types.len) |index| {
        const ty: ir.Type = @enumFromInt(index);
        const descriptor = view.desc(ty);
        if (descriptor != .result) continue;
        if (view.isRecord(descriptor.result) and view.field(descriptor.result, "a") != null) record_result = ty;
        const inner = view.desc(descriptor.result);
        if (inner == .optional and view.isRecord(inner.optional) and view.field(inner.optional, "a") != null) optional_result = ty;
    }
    const call = struct {
        fn find(m: Mutable, which: ir.ProcessCall) usize {
            for (m.code, 0..) |inst, i| {
                if (inst.op == .process_call and inst.c == @intFromEnum(which)) return i;
            }
            @panic("process call not found");
        }
    };
    const slots = program.functions[0].slots.start;
    {
        var changed = try Mutable.init(arena, program);
        const inst = changed.code[call.find(changed, .wait_timeout)];
        const args = changed.extra[inst.b + 1 ..][0..changed.extra[inst.b]];
        args[0] = args[1];
        try expectRejected(arena, changed.program(), "bad process call operands");
    }
    {
        var changed = try Mutable.init(arena, program);
        changed.slot_types[slots + changed.code[call.find(changed, .wait_timeout)].a] = optional_result.?;
        try expectRejected(arena, changed.program(), "bad process call operands");
    }
    {
        var changed = try Mutable.init(arena, program);
        changed.slot_types[slots + changed.code[call.find(changed, .signal)].a] = record_result.?;
        try expectRejected(arena, changed.program(), "bad process call operands");
    }
}


test "null arguments discharge only guarded inferred effects" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\proc observe() [env, error] -> Result[Unit, Error] { let _ = env.get_or("TEST_GUARD", "")?; Ok() }
        \\proc guarded(marker, value: Int = 0) -> Result[Unit, Error] { if marker != null { let _ = observe()? }; Ok() }
        \\proc absent() [] -> Result[Unit, Error] { guarded(null, 0) }
        \\proc named() [] -> Result[Unit, Error] { guarded(value: 0, marker: null) }
        \\proc variable() [] -> Result[Unit, Error] { let marker = null; guarded(marker) }
    ;
    _ = try prepared(state.allocator(), source);
}

test "guarded effect specialization keeps unconditional and nullable effects" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\proc observe() [env, error] -> Result[Unit, Error] { let _ = env.get_or("TEST_GUARD", "")?; Ok() }
        \\proc mixed(marker) -> Result[Unit, Error] { let _ = observe()?; if marker != null { let _ = observe()? }; Ok() }
        \\proc guarded(marker) -> Result[Unit, Error] { if marker != null { let _ = observe()? }; Ok() }
        \\proc unconditional() [] -> Result[Unit, Error] { mixed(null) }
        \\proc before(value: Bool?) [] -> Result[Unit, Error] { guarded(value) }
        \\proc after(value: Bool?) [] -> Result[Unit, Error] { if value == null { return guarded(value) }; Ok() }
        \\proc present(value: Bool?) [] -> Result[Unit, Error] { if value != null { return guarded(value) }; Ok() }
        \\let invalid: Int = "text"
    ;
    const result = try zxsh.prepare(state.allocator(), "guarded.xsh", source, .run);
    try testing.expect(result == .rejected);
    var violations: usize = 0;
    var mismatch = false;
    for (result.rejected.diagnostics) |diagnostic| {
        if (std.mem.eql(u8, diagnostic.code, "check.effect-violation")) violations += 1;
        if (std.mem.eql(u8, diagnostic.code, "check.type-mismatch")) mismatch = true;
        try testing.expect(!std.mem.eql(u8, diagnostic.code, "zxsh.unsupported"));
    }
    try testing.expectEqual(@as(usize, 8), violations);
    try testing.expect(mismatch);
}

test "effect chains skip disabled guarded sites" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\proc first() [env, error] -> Result[Unit, Error] { let _ = env.get_or("FIRST", "")?; Ok() }
        \\proc second() [env, error] -> Result[Unit, Error] { let _ = env.get_or("SECOND", "")?; Ok() }
        \\proc combined(marker) -> Result[Unit, Error] { if marker != null { let _ = first()? }; let _ = second()?; Ok() }
        \\proc caller() [] -> Result[Unit, Error] { combined(null) }
    ;
    const result = try zxsh.prepare(state.allocator(), "guarded.xsh", source, .run);
    try testing.expect(result == .rejected);
    var found = false;
    for (result.rejected.diagnostics) |diagnostic| {
        if (std.mem.eql(u8, diagnostic.code, "check.effect-violation") and std.mem.indexOf(u8, diagnostic.message, "`env`") != null) {
            try testing.expectEqualStrings("call chain: caller -> combined -> second", diagnostic.note.?);
            found = true;
        }
    }
    try testing.expect(found);
}

test "the verifier rejects set updates with a mismatched item" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "let values = set.from([\"a\"])\nlet number = 1\nlet added = values.add(\"b\")\n");
    var forged = try Mutable.init(arena, program);
    forged.code[forged.find(0, .set_add)].c = forged.code[forged.find(0, .const_int)].a;
    try expectRejected(arena, forged.program(), "bad set update");

    const conversion = try prepared(arena, "let values = set.from([\"a\"])\nlet full: NonEmpty[Str] = [\"b\"]\nlet list = values.to_list()\n");
    var forged_list = try Mutable.init(arena, conversion);
    const output = forged_list.code[forged_list.find(0, .set_to_list)].a + forged_list.functions[0].slots.start;
    const view: ir.types.View = .{ .descs = conversion.types };
    const nonempty = for (conversion.slot_types) |ty| {
        if (view.desc(ty) == .nonempty) break ty;
    } else return error.TestUnexpectedResult;
    forged_list.slot_types[output] = nonempty;
    try expectRejected(arena, forged_list.program(), "an operation cannot establish a NonEmpty value");
}

test "Any cannot forge a callable list signature" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "callable.xsh",
        \\type Callback = pure(value: Int) -> Int
        \\let input: Any = [1]
        \\let callbacks = input.require(List[Callback])?
        \\print ${callbacks[0](1)}
    , .run);
    try testing.expect(result == .rejected);
    for (result.rejected.diagnostics) |diagnostic| {
        if (std.mem.eql(u8, diagnostic.code, "zxsh.unsupported") and std.mem.indexOf(u8, diagnostic.message, "schema containing callable values") != null) return;
    }
    return error.TestUnexpectedResult;
}

test "verifier rejects a forged callable list schema" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena,
        \\type Callback = pure(value: Int) -> Int
        \\pure add(value: Int) -> Int { value + 1 }
        \\let callbacks: List[Callback] = [add]
        \\let input: Any = [1]
        \\let checked = input.require(List[Int])?
        \\print ${callbacks[0](checked[0])}
    );
    var changed = try Mutable.init(arena, program);
    const list = changed.code[changed.find(0, .list_new)].a;
    changed.code[changed.find(0, .any_require)].a = list;
    try expectRejected(arena, changed.program(), "bad Any requirement");
}

test "record keys require a record input and a string list destination" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "let record = {a: 1}\nlet numbers = [2]\nlet keys = record.keys()\n");
    var changed = try Mutable.init(arena, program);
    const index = changed.find(0, .record_keys);
    const instruction = changed.code[index];
    const numbers = changed.code[changed.find(0, .list_new)].a;
    changed.code[index].b = numbers;
    try expectRejected(arena, changed.program(), "bad record_keys");
    changed.code[index] = instruction;
    changed.code[index].a = numbers;
    try expectRejected(arena, changed.program(), "bad record_keys");
}

test "the verifier checks JSON encode operands and failure origin" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let raw = b\"a\"\nlet encoded = json.encode([2, 7])\n");
    {
        var m = try Mutable.init(arena, p);
        const encode = m.find(0, .json_encode);
        m.code[encode].b = m.code[m.find(0, .const_str)].a;
        try expectRejected(arena, m.program(), "bad JSON encode");
    }
    {
        var m = try Mutable.init(arena, p);
        m.code[m.find(0, .json_encode)].span = ir.none;
        try expectRejected(arena, m.program(), "bad JSON encode");
    }
}

test "json.write_lines consumes concrete JSON lists without erasing their element types" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\type Row = {name: Str}
        \\let root = fs.tempdir()?
        \\defer root.close()?
        \\let path = fp"{root.host_path()?}/rows.jsonl"
        \\let rows: List[Row] = [{name: "demo"}]
        \\json.write_lines(path, values: rows)?
        \\print path.read_text()?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("{\"name\":\"demo\"}\n\n", ran.stdout);
    try expectDiagnostic(arena, "let values: Any = [1]\njson.write_lines(p\"out\", values)?\n", "check.dynamic-boundary");
    try expectDiagnostic(arena, "let values = [b\"bytes\"]\njson.write_lines(p\"out\", values)?\n", "check.json-compatible");
    try expectDiagnostic(arena, "let values = [1]\nlet encoded = json.encode_lines(values)\n", "check.type-mismatch");
}

test "FsRoot resolves link parents beneath the descriptor without following the leaf" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var fixture = testing.tmpDir(.{});
    defer fixture.cleanup();
    const io = testing.io;
    try fixture.dir.createDir(io, "inside", .default_dir);
    try fixture.dir.createDir(io, "outside", .default_dir);
    try fixture.dir.writeFile(io, .{ .sub_path = "inside/file.txt", .data = "bytes" });
    try fixture.dir.symLink(io, "file.txt", "inside/link", .{});
    try fixture.dir.symLink(io, "../outside", "inside/escape", .{ .is_directory = true });
    try fixture.dir.symLink(io, "target", "outside/link", .{});
    const root_path = try fixture.dir.realPathFileAlloc(io, "inside", arena);
    const script_path = try std.fs.path.join(arena, &.{ root_path, "case.xsh" });
    const source =
        \\let script = process.script_path()?
        \\let root = fs.open_root(script.parent())?
        \\let leaf = root.readlink_result(p"link")?
        \\assert leaf.state == "observed"
        \\assert leaf.target == p"file.txt"
        \\let info = root.metadata(p"link")?
        \\assert info.name == "link"
        \\assert info.kind == "file"
        \\assert info.size == 5
        \\assert root.metadata(p"escape/link") is Err(_)
        \\let escaped = root.readlink_result(p"escape/link")?
        \\assert escaped.state != "observed"
        \\assert escaped.target == null
    ;
    const p = try zxsh.prepare(arena, script_path, source, .run);
    try testing.expect(p == .program);
    var env: std.process.Environ.Map = .init(arena);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .script_path = script_path,
        .args = &.{},
        .env = &env,
        .source = p.program.source,
    }, p.program.ir);
    try testing.expectEqualStrings("", err.written());
    try testing.expectEqual(@as(u8, 0), status);
}

test "the verifier rejects path mutations without a Result destination" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "let entry = p\"entry\"\nentry.mkdir()?\nentry.write(\"text\")?\nentry.write_atomic(\"text\")?\n");
    for ([_]ir.Op{ .path_mkdir, .path_write, .path_write_atomic }) |op| {
        var malformed = try Mutable.init(arena, program);
        const index = malformed.find(0, op);
        malformed.code[index].a = malformed.code[index].b;
        try expectRejected(arena, malformed.program(), if (op == .path_mkdir) "bad path mkdir" else "bad path write");
    }
}

test "the verifier rejects malformed FsRoot open and read operands" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let n = 5\nlet root = fs.open_root(p\".\")?\nlet result = root.read_result(p\"entry\", max_bytes: n)\n");
    var malformed = try Mutable.init(arena, p);
    const open = malformed.find(0, .fs_open_root);
    malformed.code[open].b = malformed.code[malformed.find(0, .const_int)].a;
    try expectRejected(arena, malformed.program(), "bad fs.open_root");
    var invalid_read = try Mutable.init(arena, p);
    const read = invalid_read.find(0, .fs_root_read);
    invalid_read.code[read].d = invalid_read.code[read].b;
    try expectRejected(arena, invalid_read.program(), "bad FsRoot.read_result");
}

test "an opened FsRoot is owned through aliases and allocation failures" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const program = try zxsh.prepare(arena_state.allocator(), "fs-root.xsh",
        \\pure copy(root: FsRoot) -> FsRoot { root }
        \\let root = fs.open_root(p".")?
        \\let alias = copy(root)
        \\let _ = alias
    , .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "the verifier checks JSON decode input, lookup fallback, and edit path" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let doc = json.decode(\"{}\")?\nlet value = json.get(doc, [\"key\"], 7)\nlet updated = json.set(doc, [\"key\"], 7)\n");
    var invalid_input = try Mutable.init(arena, p);
    invalid_input.code[invalid_input.find(0, .json_decode)].b = invalid_input.code[invalid_input.find(0, .const_int)].a;
    try expectRejected(arena, invalid_input.program(), "bad JSON decode");
    var invalid_fallback = try Mutable.init(arena, p);
    invalid_fallback.code[invalid_fallback.find(0, .json_get)].d = ir.none;
    try expectRejected(arena, invalid_fallback.program(), "bad JSON lookup result");
    var invalid_path = try Mutable.init(arena, p);
    const edit = invalid_path.find(0, .json_edit);
    invalid_path.code[edit].c = invalid_path.code[edit].b;
    try expectRejected(arena, invalid_path.program(), "bad JSON edit");
}

test "JSON decoding, lookup, and edits release owned values on allocation failure" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\let document = json.decode("{\"list\":[{\"answer\":42}]}")?
        \\assert json.get(document, ["list", 0, "answer"], -1) == 42
        \\assert json.get(document, ["missing"], "fallback") == "fallback"
        \\let edited = json.set(document, ["list", 0, "extra"], [7])?
        \\let removed = json.remove(edited, ["list", 0, "answer"])?
        \\assert json.get(removed, ["list", 0, "extra", 0], -1) == 7
        \\assert json.get(document, ["list", 0, "answer"], -1) == 42
        \\assert json.decode("{\"k\":1,\"k\":2}") is Err(_)
    ;
    const program = try zxsh.prepare(arena_state.allocator(), "json-decode.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "the verifier rejects invalid bytes unpack operands" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let result = bytes.unpack_be(b\"a\", 1, 0)\nlet later = 4\n");
    {
        var m = try Mutable.init(arena, p);
        const unpack = m.find(0, .bytes_unpack_be);
        m.code[unpack].b = m.code[unpack].c;
        try expectRejected(arena, m.program(), "bad bytes.unpack_be");
    }
    {
        var m = try Mutable.init(arena, p);
        const unpack = m.find(0, .bytes_unpack_be);
        m.code[unpack].d = m.code[unpack].b;
        try expectRejected(arena, m.program(), "bad bytes.unpack_be");
    }
    {
        var m = try Mutable.init(arena, p);
        const unpack = m.find(0, .bytes_unpack_be);
        const later = for (m.code[unpack + 1 ..]) |instruction| {
            if (instruction.op == .const_int) break instruction.a;
        } else return error.TestUnexpectedResult;
        m.code[unpack].d = later;
        try expectRejected(arena, m.program(), "read before it is written");
    }
}

test "the verifier rejects invalid random byte instructions" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "let value = random.bytes(1)\n");
    {
        var changed = try Mutable.init(arena, program);
        const random = changed.find(0, .random_bytes);
        changed.code[random].b = changed.code[random].a;
        try expectRejected(arena, changed.program(), "bad random bytes");
    }
    {
        var changed = try Mutable.init(arena, program);
        changed.code[changed.find(0, .random_bytes)].span = @intCast(program.spans.len);
        try expectRejected(arena, changed.program(), "span index out of bounds");
    }
}

test "the verifier preserves item and NonEmpty proofs for list concatenation" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const p = try prepared(arena, "let source: NonEmpty[Path] = [p\"/x\"]\nlet wrong: NonEmpty[Int] = [1]\nlet output: NonEmpty[Union[Str, Path]] = [@source]\n");
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, p));
    var m = try Mutable.init(arena, p);
    const f = m.functions[0];
    const view: ir.types.View = .{ .descs = p.types };
    const wrong = for (m.code[f.code.start..f.code.end()]) |inst| {
        if (inst.op != .list_new) continue;
        const desc = view.desc(p.slot_types[f.slots.start + inst.a]);
        if (desc == .nonempty and desc.nonempty == .int) break inst.a;
    } else return error.TestUnexpectedResult;
    m.code[m.find(0, .list_concat)].c = wrong;
    try expectRejected(arena, m.program(), "bad list_concat");
}

test "allocation failures release recursively delegated producers" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\stream rows(n) {
        \\  defer { print "closed" }
        \\  if n > 0 { yield @rows(n - 1) }
        \\  yield n
        \\}
        \\proc main() { for item in rows(4) { print $item; break } }
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "an ungrounded recursive stream is refused before execution" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source = "stream rows(value) { yield @rows(value) }\nlet source = rows(7)\nfor item in source { print $item }\n";
    try testing.expect((try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run)) == .rejected);
}

test "recursive producers with stream parameters are refused before execution" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\stream source() -> Stream[Int] { yield 1 }
        \\stream forward(input: Stream[Int], count: Int) [error] -> Stream[Int] {
        \\  if count > 0 { yield @forward(input, count - 1) } else { yield @input }
        \\}
        \\proc main() [error] { print "not reached"; let input = source(); for item in forward(input, 1) { print $item } }
        \\
    ;
    try testing.expect((try zxsh.prepare(arena_state.allocator(), "stream.xsh", source, .run)) == .rejected);
}

test "environment path mutations release allocations on failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\env.PATH.prepend("/first")?
        \\env.PATH.append("/last")?
        \\assert env.PATH.pop()? == p"/last"
    ;
    const program = try zxsh.prepare(state.allocator(), "paths.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "the verifier rejects malformed environment path mutations" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "let _ = env.PATH.append(p\"/path\")\n");
    var changed = try Mutable.init(arena, program);
    const instruction = changed.find(0, .env_path_change);
    changed.code[instruction].c = changed.code[instruction].b;
    try expectRejected(arena, changed.program(), "bad environment path argument");
}

test "file line streams release allocations on failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    try temporary.dir.writeFile(testing.io, .{ .sub_path = "lines", .data = "first\nsecond\n" });
    const path = try temporary.dir.realPathFileAlloc(testing.io, "lines", arena);
    const source = try std.fmt.allocPrint(arena, "for value in p\"{s}\".lines()? {{ assert value == \"first\" or value == \"second\" }}\n", .{path});
    const program = try zxsh.prepare(arena, "streams.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "unresolved fresh Result holes are rejected before lowering" {
    for ([_][]const u8{
        "pure keep(value) { value }\nlet item = keep(Err(\"x\"))\nprint \"not reached\"\n",
        "pure keep(value) { value }\nlet item = keep(Err(Err(\"x\")))\nprint \"not reached\"\n",
        "pure keep(value) { value }\nlet expected: Result[Any, Str] = Err(\"x\")\nprint \"not reached\"\nassert keep(Err(\"x\")) == expected\n",
        "pure keep(value) { value }\ntype Input = {x: Str?}\nlet input: Input = {x: null}\nlet item = keep(Err(input.x))\nprint \"not reached\"\n",
    }) |source| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        try testing.expect((try zxsh.prepare(arena_state.allocator(), "result.xsh", source, .run)) == .rejected);
    }
}

test "optional text Result errors retain distinct payloads across allocation failures" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const source =
        \\pure keep(value) { value }
        \\let expected: Result[Int, Str] = Err("")
        \\type Input = {x: Str?}
        \\pure same(value) -> Bool { keep(Err(value.x)) == expected }
        \\let missing: Input = {x: null}
        \\let empty: Input = {x: ""}
        \\assert ! same(missing)
        \\assert same(empty)
        \\
    ;
    const p = try zxsh.prepare(arena_state.allocator(), "result.xsh", source, .run);
    try testing.expect(p == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ p, 0 });
}

test "the verifier rejects non-text optional Result error types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "pure keep(value) { value }\nlet expected: Result[Int, Str] = Err(\"\")\ntype Input = {x: Str?}\npure same(value) -> Bool { keep(Err(value.x)) == expected }\nlet missing: Input = {x: null}\nassert ! same(missing)\n";
    var p = try prepared(arena, source);
    const descs = try arena.dupe(ir.types.Desc, p.types);
    var changed = false;
    for (descs) |*desc| {
        if (desc.* != .typed_result) continue;
        const failure = desc.typed_result.failure;
        if (p.types[@intFromEnum(failure)] != .optional) continue;
        desc.typed_result.failure = .int;
        changed = true;
        break;
    }
    try testing.expect(changed);
    p.types = descs;
    try expectRejected(arena, p, "a typed result of invalid types");
}

test "the verifier rejects an invalid environment path membership needle" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena, "let needle = 1\nlet _ = p\"/test\" in env.PATH\n");
    var changed = try Mutable.init(arena, program);
    const contains = changed.find(0, .contains);
    changed.code[contains].b = changed.code[changed.find(0, .const_int)].a;
    try expectRejected(arena, changed.program(), "contains of a non-Path in env.PATH");
}

test "record guard and stream bindings release owned values on allocation failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\type Row = {name: Str}
        \\pure row() -> Result[Row] { Ok({name: "selected"}) }
        \\stream rows() [] -> Stream[Record] { yield {name: "streamed"} }
        \\proc work() [error] {
        \\  guard let {name} = row() else { return }
        \\  assert name == "selected"
        \\  for item in rows() {
        \\    let {name: selected} = item.require(Row)?
        \\    assert selected == "streamed"
        \\    break
        \\  }
        \\}
        \\work()
        \\
    ;
    const program = try zxsh.prepare(state.allocator(), "record-bindings.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "map iteration releases partially built entry snapshots" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const source =
        \\var items: Map[List[Str]] = {z: ["last"], a: ["first"]}
        \\for {key, value} in items {
        \\  items["z"] = []
        \\  assert !value.is_empty()
        \\}
    ;
    const program = try zxsh.prepare(arena.allocator(), "map-entries.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "inferred record copies retain shape and reject invalid stores" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\type Row = {name: Str, count: Int}
        \\pure copied(row, name) -> Row { {...row, name: name, count: 2} }
        \\let original: Row = {name: "before", count: 1}
        \\let after = copied(original, "after")
        \\assert original.name == "before"
        \\assert after.name == "after"
        \\assert after.count == 2
    ;
    const program = try zxsh.prepare(arena, "copy.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    const invalid = [_][]const u8{
        "type Row = {name: Str, count: Int}\npure copied(row, name) -> Row { {...row, name: name} }\nprint \"before\"\nlet value: Row = {name: \"ok\", count: 1}\nlet _ = copied(value, 7)\n",
        "type Row = {name: Str, count: Int}\npure copied(row) -> Row { {...row, name: \"changed\"} }\nprint \"before\"\nlet _ = copied({name: \"ok\"})\n",
        "type Row = {name: Str, count: UInt}\npure copied(row, count: Int) -> Row { {...row, count: count} }\nprint \"before\"\nlet value: Row = {name: \"ok\", count: 1}\nlet _ = copied(value, -1)\n",
    };
    for (invalid) |text| switch (try zxsh.prepare(arena, "invalid.xsh", text, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |diagnostics| try testing.expect(diagnostics.diagnostics.len != 0),
    };
}

test "inferred null guarded projections close only branch-local types" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\pure selected(value) -> Bool { if value != null { value.x == "hi" } else { false } }
        \\type Input = {x: Str?}
        \\let value: Input? = {x: "hi"}
        \\assert selected(value)
        \\assert !selected(null)
    ;
    const program = try zxsh.prepare(arena, "guard.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    const escaping = "pure selected(value) { if value != null { value.x } else { \"fallback\" } }\nassert selected(null) == \"fallback\"\n";
    const selected = try zxsh.prepare(arena, "escaping.xsh", escaping, .run);
    try testing.expect(selected == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ selected, 0 });
    const invalid = "pure selected(value, flag) -> Int { if flag != null { value + 1 } else { 0 } }\nprint \"before\"\nlet _ = selected(\"bad\", \"present\")\n";
    switch (try zxsh.prepare(arena, "invalid.xsh", invalid, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expect(result.diagnostics.len != 0),
    }
}

test "inferred guarded Result fields retain nested completion and failures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\type Row = {name: Str}
        \\proc retained(row, value) { let _ = row?.name; value }
        \\let ok: Result[Row, Str] = Ok({name: "demo"})
        \\let failure: Result[Row, Str] = Err("outer")
        \\let nested: Result[Result[Row, Str], Str] = Ok(Err("inner"))
        \\assert retained(ok, Err("inner")) == nested
        \\assert nested == retained(ok, Err("inner"))
        \\let failed: Result[Result[Row, Str], Str] = Err("outer")
        \\assert retained(failure, Err("inner")) == failed
    ;
    const program = try zxsh.prepare(arena, "guarded-result.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    const invalid = [_][]const u8{
        "proc retained(row, value) { let _ = row?.name; value }\nprint \"before\"\nlet row: Result[Int, Str] = Ok(7)\nlet _ = retained(row, 1)\n",
        "type Row = {name: Str}\nproc retained(row, value) { let _ = row?.name; value }\nlet row: Result[Row, Str] = Ok({name: \"demo\"})\nlet nested: Result[Result[Int, Str], Str] = Ok(Err(\"inner\"))\nprint \"before\"\nassert retained(row, Err(\"inner\")) == nested\nassert retained(row, Err(7)) == nested\n",
        "type Row = {name: Str}\nproc retained(row) { let _ = row?.name; let other: Result[Int, Str] = Ok(7); other? }\nprint \"before\"\nlet row: Result[Row, Str] = Ok({name: \"demo\"})\nlet _ = retained(row)\n",
    };
    for (invalid) |text| switch (try zxsh.prepare(arena, "invalid.xsh", text, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expect(result.diagnostics.len != 0),
    };
}

test "record value branches widen optional fields without changing aliases" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\type Options = {output: Str?, tries: Int}
        \\pure apply(options: Options, key: Str, value: Str) -> Options {
        \\  match key { "o" => {...options, output: value}, else => options }
        \\}
        \\let original: Options = {output: null, tries: 1}
        \\var changed = apply(original, "o", "x")
        \\assert changed.output == "x"
        \\changed.output = null
        \\assert original.output == null
    ;
    const program = try zxsh.prepare(state.allocator(), "record-match.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "inferred indexed values assigned to optional locals release allocations" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\pure pick(items, index: Int) -> Str? {
        \\  var found: Str? = null
        \\  if index < items.len() { found = items[index] }
        \\  found
        \\}
        \\assert pick(["a", "b"], 1) == "b"
        \\assert pick(["a"], 3) == null
    ;
    const program = try zxsh.prepare(state.allocator(), "optional-store.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "inferred emptiness checks multiple container representations" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\pure empty(value) -> Bool { value.is_empty() }
        \\assert empty("")
        \\assert !empty(b"a")
        \\let items: List[Int] = []
        \\assert empty(items)
        \\let entries: Map[Str, Int] = {a: 1}
        \\assert !empty(entries)
        \\let values: Set[Int] = set.empty()
        \\assert empty(values)
    ;
    const program = try zxsh.prepare(state.allocator(), "empty.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    const invalid = "pure empty(value) -> Bool { value.is_empty() }\nprint \"before\"\nlet _ = empty(7)\n";
    switch (try zxsh.prepare(state.allocator(), "invalid.xsh", invalid, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expect(result.diagnostics.len != 0),
    }
}

test "an inferred optional record join preserves wider branch fields" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\pure choose(present: Bool, narrow: Bool, value) {
        \\  let row = if present { {item: value} } else { null }
        \\  if narrow { row } else { {item: value, extra: 1} }
        \\}
        \\assert choose(false, true, "gone") == null
        \\assert choose(true, true, "kept")?.item == "kept"
        \\let wide = choose(false, false, 7)
        \\assert wide?.item == 7
        \\assert json.encode(wide)? == "{\"extra\":1,\"item\":7}"
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "inferred values in optional record fields retain deferred constraints" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\type Options = {output: Str?, tries: Int}
        \\pure number(text: Str) -> Int { text.byte_len() }
        \\pure make(value) -> Options {
        \\  let options: Options = {output: value, tries: 1}
        \\  {...options, tries: number(value)}
        \\}
        \\pure box(value) -> Options { let options: Options = {output: value, tries: 1}; options }
        \\assert make("xyz").tries == 3
        \\assert make("xyz").output == "xyz"
        \\assert box(null).output == null
        \\assert box("yes").output == "yes"
    ;
    const program = try zxsh.prepare(state.allocator(), "optional-field.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    const invalid = "type Options = {output: Str?, tries: Int}\npure box(value) -> Options { let options: Options = {output: value, tries: 1}; options }\nprint \"before\"\nlet _ = box(7)\n";
    switch (try zxsh.prepare(state.allocator(), "invalid.xsh", invalid, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expect(result.diagnostics.len != 0),
    }
}

test "grouped map updates release intermediate maps and lists" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const source =
        \\let base: Map[List[Str]] = {a: ["first"]}
        \\let updated = base.push("a", "next").push("z", "last")
        \\let result = updated.remove("z").remove("missing")
        \\assert result["a"] == ["first", "next"] and base["a"] == ["first"]
    ;
    const program = try zxsh.prepare(arena.allocator(), "map-update.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "empty inferred record fields close from input and later uses" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\type Parsed = {code: List[Int], at: Int}
        \\pure same(value) { value }
        \\pure show(value: Parsed) -> Int { value.at }
        \\pure width(state) { let cleared = same({...state, code: []}); show(cleared) }
        \\let start: Parsed = {code: [7], at: 4}
        \\assert width(start) == 4
        \\assert start.code.len() == 1
    ;
    const program = try zxsh.prepare(state.allocator(), "empty-record.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    const invalid = [_][]const u8{
        "pure no_anchor() -> Int { let row = {items: []}; 1 }\nprint \"before\"\nprint ${no_anchor()}\n",
        "type Input = {items: NonEmpty[Int]}\npure clear(input) { {...input, items: []} }\nprint \"before\"\nlet input: Input = {items: [1]}\nlet _ = clear(input)\n",
    };
    for (invalid) |text| switch (try zxsh.prepare(state.allocator(), "invalid.xsh", text, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expect(result.diagnostics.len != 0),
    };
}

test "bytes and path membership preserve type checks and verifier contracts" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\let flag = true
        \\assert b"bc" in b"abcd".slice(1, length: 2)
        \\assert b"" in b""
        \\assert b"x" not in b"abc"
        \\assert p"foo" in p"foobar"
        \\assert "bar" in p"foobar"
        \\assert "z" not in p"foobar"
    ;
    const program = try prepared(arena, source);
    const status, _ = try execute(arena, program);
    try testing.expectEqual(@as(u8, 0), status);
    const invalid = [_]struct { source: []const u8, code: []const u8 }{
        .{ .source = "let x = 1 in b\"abc\"\n", .code = "check.type-mismatch" },
        .{ .source = "let x = b\"a\" in p\"abc\"\n", .code = "check.membership-type" },
    };
    for (invalid) |case| {
        switch (try zxsh.prepare(arena, "invalid.xsh", case.source, .run)) {
            .program => return error.TestUnexpectedResult,
            .rejected => |result| try testing.expectEqualStrings(case.code, result.diagnostics[0].code),
        }
    }
    var modified = try Mutable.init(arena, program);
    const contains = modified.find(0, .contains);
    modified.code[contains].b = modified.code[modified.find(0, .const_bool)].a;
    try expectRejected(arena, modified.program(), "contains of a non-Bytes in Bytes");
}

test "unsupported return types do not produce cascading missing return diagnostics" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    switch (try zxsh.prepare(arena, "invalid.xsh", "proc fail() -> Result[Unit, ProcessHandle] { assert false }\n", .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| {
            try testing.expectEqual(@as(usize, 1), result.diagnostics.len);
            try testing.expectEqualStrings("zxsh.unsupported", result.diagnostics[0].code);
        },
    }
}

test "assertion diagnostics bound record field rendering" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const field = try arena.alloc(u8, 10000);
    @memset(field, 'a');
    const text = try std.fmt.allocPrint(arena, "let actual = {{{s}: null}}\nassert \"missing\" in actual\n", .{field});
    const p = try prepared(arena, text);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator, .io = testing.io, .out = &out.writer, .err = &err.writer,
        .executable = "zxsh", .args = &.{}, .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", text),
    }, p);
    try testing.expectEqual(@as(u8, 3), status);
    try testing.expect(err.written().len < 4096);
    try testing.expect(std.mem.indexOf(u8, err.written(), "aaaaaaaaaa") != null);
}

test "nominal record identity is checked by the verifier" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const record: ir.Type = @enumFromInt(hand_types.len);
    const nominal: ir.Type = @enumFromInt(hand_types.len + 1);
    const descriptors = hand_types ++ [_]ir.types.Desc{
        .{ .record = &.{} },
        .{ .nominal_record = .{ .module = 0, .name = "Package", .base = record } },
    };
    var program = try entryProgram(arena, &.{ record, nominal }, &.{
        .{ .op = .record_new, .a = 0, .b = 0 },
        .{ .op = .copy, .a = 1, .b = 0 },
        .{ .op = .halt, .a = ir.none },
    }, &.{});
    program.types = &descriptors;
    program.extra = &.{0};
    try expectRejected(arena, program, "copy between different types");
    program.code = &.{
        .{ .op = .record_new, .a = 1, .b = 0 },
        .{ .op = .copy, .a = 0, .b = 1 },
        .{ .op = .halt, .a = ir.none },
    };
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, program));
}

test "nominal record identity remains directional inside collections" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var table = try types.Table.init(arena);
    const record = (try table.record(arena, &.{.{ .name = "name", .ty = .str }})).?;
    const package = try table.nominalRecord(arena, 0, "Package", record);
    const release = try table.nominalRecord(arena, 0, "Release", record);
    try testing.expect(table.assignable(package, record));
    try testing.expect(!table.assignable(record, package));
    try testing.expect(!table.assignable(release, package));
    const optional_name = try table.optional(arena, .str);
    const nullable_record = (try table.record(arena, &.{.{ .name = "name", .ty = .null }})).?;
    const nullable_base = (try table.record(arena, &.{.{ .name = "name", .ty = optional_name }})).?;
    const nullable_nominal = try table.nominalRecord(arena, 0, "Nullable", nullable_base);
    try testing.expect(table.assignable(nullable_record, nullable_base));
    try testing.expect(!table.assignable(nullable_record, nullable_nominal));
    const package_list = try table.list(arena, package);
    const record_list = try table.list(arena, record);
    try testing.expect(table.assignable(package_list, record_list));
    try testing.expect(!table.assignable(record_list, package_list));
    const filled_inner = (try table.record(arena, &.{.{ .name = "value", .ty = .str }})).?;
    const empty_inner = (try table.record(arena, &.{})).?;
    const nested_source = (try table.record(arena, &.{.{ .name = "nested", .ty = filled_inner }})).?;
    const nested_target_base = (try table.record(arena, &.{.{ .name = "nested", .ty = empty_inner }})).?;
    const nested_target_nominal = try table.nominalRecord(arena, 0, "NestedTarget", nested_target_base);
    try testing.expect(table.view().recordListItemFits(nested_source, nested_target_base));
    try testing.expect(!table.view().recordListItemFits(nested_source, nested_target_nominal));
    const family = try table.errorFamily(arena, .{ .module = 0, .name = "Failure", .variants = &.{.{ .name = "Bad", .fields = &.{.{ .name = "message", .ty = .str }} }} });
    const payload = (try table.record(arena, &.{.{ .name = "failure", .ty = family }})).?;
    const envelope = try table.nominalRecord(arena, 0, "Envelope", payload);
    try testing.expect(!table.assignable(envelope, .any));
}

test "the verifier rejects nominal type tests even inside containers" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const record: ir.Type = @enumFromInt(hand_types.len);
    const nominal: ir.Type = @enumFromInt(hand_types.len + 1);
    const list: ir.Type = @enumFromInt(hand_types.len + 2);
    const optional: ir.Type = @enumFromInt(hand_types.len + 3);
    const nested: ir.Type = @enumFromInt(hand_types.len + 4);
    const descriptors = hand_types ++ [_]ir.types.Desc{
        .{ .record = &.{} },
        .{ .nominal_record = .{ .module = 0, .name = "Package", .base = record } },
        .{ .list = nominal },
        .{ .optional = list },
        .{ .record = &.{.{ .name = "items", .ty = optional }} },
    };
    const instructions = [_]ir.Inst{
        .{ .op = .record_new, .a = 0, .b = 0 },
        .{ .op = .copy, .a = 1, .b = 0 },
        .{ .op = .is_type, .a = 2, .b = 1, .c = @intFromEnum(nominal) },
        .{ .op = .halt, .a = ir.none },
    };
    var program = try entryProgram(arena, &.{ record, .any, .bool }, &instructions, &.{});
    program.types = &descriptors;
    program.extra = &.{0};
    for ([_]ir.Type{ nominal, list, optional, nested }) |member| {
        var code = instructions;
        code[2].c = @intFromEnum(member);
        program.code = &code;
        try expectRejected(arena, program, "bad is_type member");
    }
    var scalar = instructions;
    scalar[2].c = @intFromEnum(ir.Type.int);
    program.code = &scalar;
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, program));
}

test "Any schema validation checks optional and map nominal payloads" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const empty: ir.Type = @enumFromInt(hand_types.len);
    const schema: ir.Type = @enumFromInt(hand_types.len + 1);
    const nominal: ir.Type = @enumFromInt(hand_types.len + 2);
    const optional: ir.Type = @enumFromInt(hand_types.len + 3);
    const source_map: ir.Type = @enumFromInt(hand_types.len + 4);
    const target_map: ir.Type = @enumFromInt(hand_types.len + 5);
    const mixed_map: ir.Type = @enumFromInt(hand_types.len + 6);
    const descriptors = hand_types ++ [_]ir.types.Desc{
        .{ .record = &.{} },
        .{ .record = &.{.{ .name = "name", .ty = .str }} },
        .{ .nominal_record = .{ .module = 0, .name = "Package", .base = schema } },
        .{ .optional = nominal },
        .{ .map = .{ .key = .str, .value = empty } },
        .{ .map = .{ .key = .str, .value = nominal } },
        .{ .map = .{ .key = .any, .value = empty } },
    };
    var program = try entryProgram(arena, &.{ empty, .any, optional }, &.{
        .{ .op = .record_new, .a = 0, .b = 0 },
        .{ .op = .copy, .a = 1, .b = 0 },
        .{ .op = .any_require, .a = 2, .b = 1, .span = 0 },
        .{ .op = .halt, .a = ir.none },
    }, &.{});
    program.types = &descriptors;
    program.extra = &.{0};
    program.spans = &.{ .{ .start = 0, .end = 1 }, .{ .start = 0, .end = 1 } };
    const optional_status, const optional_error = try execute(arena, program);
    try testing.expectEqual(@as(u8, 3), optional_status);
    try testing.expect(std.mem.indexOf(u8, optional_error, "missing required field name") != null);

    program.slot_types = &.{ .null, .any, optional };
    program.code = &.{
        .{ .op = .const_null, .a = 0 },
        .{ .op = .copy, .a = 1, .b = 0 },
        .{ .op = .any_require, .a = 2, .b = 1, .span = 0 },
        .{ .op = .halt, .a = ir.none },
    };
    const null_status, _ = try execute(arena, program);
    try testing.expectEqual(@as(u8, 0), null_status);

    program.slot_types = &.{ empty, .str, source_map, .any, target_map };
    var map_function = program.functions[0];
    map_function.slots.len = 5;
    map_function.code.len = 6;
    program.functions = (&map_function)[0..1];
    program.strings = &.{"item"};
    program.extra = &.{ 0, 2, 1, 0 };
    program.code = &.{
        .{ .op = .record_new, .a = 0, .b = 0 },
        .{ .op = .const_str, .a = 1, .b = 0 },
        .{ .op = .map_new, .a = 2, .b = 1 },
        .{ .op = .copy, .a = 3, .b = 2 },
        .{ .op = .any_require, .a = 4, .b = 3, .span = 0 },
        .{ .op = .halt, .a = ir.none },
    };
    const map_status, const map_error = try execute(arena, program);
    try testing.expectEqual(@as(u8, 3), map_status);
    try testing.expect(std.mem.indexOf(u8, map_error, "missing required field name") != null);
    try testing.expect(std.mem.indexOf(u8, map_error, "$[\"item\"]") != null);

    program.slot_types = &.{ empty, .int, .str, .any, .any, mixed_map, .any, target_map };
    map_function.slots.len = 8;
    map_function.code.len = 9;
    program.ints = &.{1};
    program.extra = &.{ 0, 4, 3, 0, 4, 0 };
    program.code = &.{
        .{ .op = .record_new, .a = 0, .b = 0 },
        .{ .op = .const_int, .a = 1, .b = 0 },
        .{ .op = .const_str, .a = 2, .b = 0 },
        .{ .op = .copy, .a = 3, .b = 1 },
        .{ .op = .copy, .a = 4, .b = 2 },
        .{ .op = .map_new, .a = 5, .b = 1 },
        .{ .op = .copy, .a = 6, .b = 5 },
        .{ .op = .any_require, .a = 7, .b = 6, .span = 0 },
        .{ .op = .halt, .a = ir.none },
    };
    const mixed_status, const mixed_error = try execute(arena, program);
    try testing.expectEqual(@as(u8, 3), mixed_status);
    try testing.expect(std.mem.indexOf(u8, mixed_error, "expected Str key") != null);
}

test "allocation failures release nominal map schema validation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\nominal type Package = {name: Str}
        \\type Envelope = {items: Map[Package]}
        \\let raw: Any = {items: {["item"]: {name: "valid"}}}
        \\let checked = raw.require(Envelope)?
        \\assert checked.items.get("item")?.name == "valid"
        \\
    ;
    const program = try zxsh.prepare(state.allocator(), "nominal-schema.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "wire enum schema decoding owns replacements without changing input aliases" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\enum State: Str { Ready = "ready" }
        \\type Row = {items: Map[List[State?]]}
        \\type RawItems = {a: List[Str?]}
        \\type Raw = {items: RawItems}
        \\let raw = json.decode("{\"items\":{\"a\":[\"ready\",null]}}")?
        \\let row = raw.require(Row)?
        \\let states = row.items.get("a")?
        \\assert states[0] == Ready
        \\assert states[1] == null
        \\assert raw.require(Raw)?.items.a[0] == "ready"
        \\let invalid = json.decode("{\"items\":{\"a\":[\"ready\"],\"z\":[\"invalid\"]}}")?
        \\match invalid.require(Row) {
        \\    Err(failure) => assert failure.message == "schema check failed at items[\"z\"][0]: unknown wire string \"invalid\" for State"
        \\    Ok(_) => assert false
        \\}
        \\assert invalid.require(Raw)?.items.a[0] == "ready"
        \\
    ;
    const program = try zxsh.prepare(state.allocator(), "wire-enum-schema.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "generic integer indexing specializes lists and maps with checked keys" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena,
        \\pure first(items, marker) -> Int { let _ = marker; items[0] }
        \\assert first([7], "list") == 7
        \\assert first({[0]: 9}, false) == 9
    );
    const status, _ = try execute(arena, program);
    try testing.expectEqual(@as(u8, 0), status);
    var modified = try Mutable.init(arena, program);
    const operation = search: for (modified.functions) |function| {
        const code = function.code;
        for (modified.code[code.start..code.end()], code.start..) |inst, i| {
            if (inst.op == .map_index) break :search i;
        }
    } else return error.TestUnexpectedResult;
    modified.code[operation].c = 1;
    try expectRejected(arena, modified.program(), "bad map lookup");
}

test "inferred pure nominal failures join plain completions" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\error Failure = Bad
        \\type Row = {value: Int}
        \\pure integer(failed: Bool) { return Err(Failure.Bad()) when failed; 7 }
        \\pure text(failed: Bool) { return "kept" unless failed; Err(Failure.Bad()) }
        \\pure row(failed: Bool) { return Err(Failure.Bad()) when failed; {value: 7} }
        \\let a: Result[Int, Failure] = integer(false)
        \\let b: Result[Str, Failure] = text(false)
        \\let c: Result[Row, Failure] = row(false)
        \\assert a == Ok(7)
        \\assert b == Ok("kept")
        \\assert c == Ok({value: 7})
        \\assert integer(true) is Err(_)
        \\assert text(true) is Err(_)
        \\assert row(true) is Err(_)
        \\error Detail = Bad(message: Str)
        \\pure detailed(failed: Bool) { return Err(Detail.Bad(message: "detail")) when failed; 42 }
        \\if let Err(value) = detailed(true) { assert value.message == "detail" } else { assert false }
    ;
    const program = try zxsh.prepare(state.allocator(), "completion.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
    const invalid = [_][]const u8{
        "error Failure = Bad\npure failure() { return Err(Failure.Bad()) }\nprint \"before\"\nlet _ = failure()\n",
        "error First = Bad\nerror Second = Bad\npure mixed(flag: Bool) { return Err(First.Bad()) when flag; Err(Second.Bad()) }\nprint \"before\"\nlet _ = mixed(true)\n",
        "pure mixed(flag: Bool) { if flag { Ok(1) } else { 1 } }\nprint \"before\"\nlet _ = mixed(true)\n",
    };
    for (invalid) |text_source| switch (try zxsh.prepare(state.allocator(), "invalid.xsh", text_source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |result| try testing.expect(result.diagnostics.len != 0),
    };
    const generic =
        \\error Failure = Bad
        \\pure choose(flag: Bool, value) { return Err(Failure.Bad()) when flag; value }
        \\pure choose_list(flag: Bool, value) { return Err(Failure.Bad()) when flag; [value] }
        \\pure choose_field(flag: Bool, value) { return Err(Failure.Bad()) when flag; value.x }
        \\assert choose(false, 7) == Ok(7)
        \\assert choose(true, 7) is Err(_)
        \\assert choose_list(false, 7) == Ok([7])
        \\assert choose_list(true, 7) is Err(_)
        \\assert choose_field(false, {x: 7}) == Ok(7)
        \\assert choose_field(true, {x: 7}) is Err(_)
    ;
    const instantiated = try zxsh.prepare(state.allocator(), "generic.xsh", generic, .run);
    try testing.expect(instantiated == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ instantiated, 0 });
}

test "map literal spreads are checked by the verifier" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const program = try prepared(arena,
        \\let source: Map[Int] = {one: 1}
        \\let values = {...source, ["two"]: 2}
        \\assert values.get("one")? == 1
        \\
    );
    for (0..3) |operand| {
        var changed = try Mutable.init(arena, program);
        const merge = changed.find(0, .map_merge);
        const wrong = changed.code[changed.find(0, .const_int)].a;
        switch (operand) {
            0 => changed.code[merge].a = wrong,
            1 => changed.code[merge].b = wrong,
            2 => changed.code[merge].c = wrong,
            else => unreachable,
        }
        try expectRejected(arena, changed.program(), "bad map_merge");
    }
}

test "allocation failures release map literal spreads" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\let base: Map[List[Str]] = {first: ["before"], second: ["other"]}
        \\let values = {...base, ["first"]: ["after"], last: ["tail"]}
        \\assert values.get("first")? == ["after"]
        \\assert base.get("first")? == ["before"]
        \\
    ;
    const program = try zxsh.prepare(state.allocator(), "map-literal.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "allocation failures release glob literal expansion" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const program = try zxsh.prepare(state.allocator(), "glob.xsh", "assert g\".\" == [p\".\"]\n", .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

test "inferred pure generic result keeps explicit success completions" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\error Problem = Stopped
        \\pure problem() -> Error { Problem.Stopped() }
        \\pure attempt(flag, value) { return Err(problem()) when flag; Ok(value) }
        \\let integer: Result[Int] = attempt(false, 7)
        \\let word: Result[Str] = attempt(false, "kept")
        \\assert integer == Ok(7)
        \\assert word == Ok("kept")
        \\assert attempt(true, 7) is Err(_)
    ;
    const program = try zxsh.prepare(state.allocator(), "generic-result.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 0 });
}

/// Asserts that every effect is refused up front with `zxsh.unsupported`.
fn expectRefusedSource(arena: std.mem.Allocator, source: []const u8) !void {
    const result = try zxsh.prepare(arena, "refused.xsh", source, .run);
    switch (result) {
        .rejected => |r| try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code),
        .program => {
            std.debug.print("accepted source that must be refused:\n{s}\n", .{source});
            return error.TestUnexpectedResult;
        },
    }
}

/// Asserts that the first diagnostic carries `code`.
fn expectFirstCode(arena: std.mem.Allocator, source: []const u8, code: []const u8) !void {
    const result = try zxsh.prepare(arena, "rejected.xsh", source, .run);
    switch (result) {
        .rejected => |r| try testing.expectEqualStrings(code, r.diagnostics[0].code),
        .program => {
            std.debug.print("accepted source that must be rejected with {s}:\n{s}\n", .{ code, source });
            return error.TestUnexpectedResult;
        },
    }
}

test "Unit bindings and Unit calls are read as data" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_]struct { source: []const u8, stdout: []const u8 }{
        .{ .source = "pure noop(value) { }\nlet first: Unit = noop(1)\nassert first == first\nprint \"eq\"\n", .stdout = "eq\n" },
        .{ .source = "pure noop(value) { }\nlet first: Unit = noop(1)\nlet b: Any = first\nprint \"any\"\n", .stdout = "any\n" },
        .{ .source = "pure noop(value) { }\nlet first: Unit = noop(1)\nproc f() { let c: Any = first\n print \"proc\" }\nf()\n", .stdout = "proc\n" },
        .{ .source = "pure noop(value) { }\nproc f() { let first: Unit = noop(1)\n assert first == first\n print \"local\" }\nf()\n", .stdout = "local\n" },
        .{ .source = "pure u() -> Unit {\n  var v = [1]\n  v[0] = 2\n}\npure e() -> Unit {}\nassert u() == e()\nprint \"ok\"\n", .stdout = "ok\n" },
    }) |case| {
        const ran = try runCounted(arena, case.source, &.{});
        try testing.expectEqual(@as(u8, 0), ran.status);
        try testing.expectEqualStrings(case.stdout, ran.stdout);
    }
    const unequal = try runCounted(arena, "pure e() -> Unit {}\nassert e() != e()\n", &.{});
    try testing.expectEqual(@as(u8, 3), unequal.status);
    try testing.expect(std.mem.indexOf(u8, unequal.stderr, "assertion failed: e() != e()\nleft: Unit\nright: Unit\n") != null);
}

test "Unit bindings and Unit calls stored in records are refused" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{
        "pure noop(value) { }\nlet first: Unit = noop(1)\nlet r = {value: first}\n",
        "pure noop(value) { }\nlet first: Unit = noop(1)\nlet r = [{value: first}]\n",
        "pure noop(value) { }\nlet first: Unit = noop(1)\nproc f() { let c = {seen: first} }\nf()\n",
        "pure noop(value) { }\nproc f() {\n  let first: Unit = noop(1)\n  let r = {value: first}\n}\nf()\n",
        "pure e() -> Unit {}\nlet r = {value: e()}\n",
        "pure u() -> Unit {}\npure e() -> Unit {}\nassert {value: u()} == {value: e()}\n",
    }) |source| try expectRefusedSource(arena, source);
}

test "a bare Unit binding statement is a proc command outside a block tail" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectFirstCode(arena, "pure unit() -> Unit {}\nlet u = unit()\nu\n", "check.unresolved-proc-command");
    try expectFirstCode(arena, "pure unit() -> Unit {}\nproc f() {\n  let u = unit()\n  u\n  print \"x\"\n}\nf()\n", "check.unresolved-proc-command");
    try expectFirstCode(arena, "pure unit() -> Unit {}\npure f() -> Unit {\n  let u = unit()\n  u\n  u\n}\n", "check.pure-command");
    const ran = try runCounted(arena,
        \\pure unit() -> Unit {}
        \\pure keep(u: Unit) -> Unit { u }
        \\let u = unit()
        \\for x in [1] {
        \\  u
        \\}
        \\let v = {
        \\  print "block"
        \\  u
        \\}
        \\assert keep(u) == v
        \\print "tail"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("block\ntail\n", ran.stdout);
}

test "iterating a typed Result map source checks its failure against the context" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const script = try runCounted(arena,
        \\pure good() -> Result[Map[Int], Str] { {first: 4} }
        \\for {key, value} in good() { print $key $value }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), script.status);
    try testing.expectEqualStrings("first 4\n", script.stdout);
    const incompatible = try zxsh.prepare(arena, "test.xsh",
        \\pure good() -> Result[Map[Int], Str] { {first: 4} }
        \\proc f() -> Result[Int] {
        \\  var n = 0
        \\  for {key, value} in good() { n += value }
        \\  return Ok(n)
        \\}
        \\print "${f()?}"
        \\
    , .run);
    switch (incompatible) {
        .program => return error.TestUnexpectedResult,
        .rejected => |details| try testing.expectEqualStrings("check.try-error", details.diagnostics[0].code),
    }
    const ran = try runCounted(arena,
        \\error E = Bad
        \\pure good() -> Result[Map[Int], E] { {first: 4} }
        \\pure total() -> Result[Int, E] {
        \\  var n = 0
        \\  for {key, value} in good() { n += value }
        \\  return Ok(n)
        \\}
        \\assert total() == Ok(4)
        \\print "ok"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("ok\n", ran.stdout);
}

test "a discarded empty map is refused in a script body and accepted in callables" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{
        "map.empty()\nprint \"ran\"\n",
        "print \"a\"\nmap.empty()\nprint \"ran\"\n",
        "let _ = map.empty()\nprint \"ran\"\n",
        "if true { map.empty() }\nprint \"ran\"\n",
        "test t { map.empty() }\n",
    }) |source| try expectRefusedSource(arena, source);
    const ran = try runCounted(arena,
        \\proc discard() { map.empty()
        \\  print "proc" }
        \\pure keep() -> Int { map.empty()
        \\  1 }
        \\discard()
        \\assert keep() == 1
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("proc\n", ran.stdout);
}

test "assertion reports truncate string content inside its quotes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const cases = [_]struct { count: usize, ellipsis: bool }{
        .{ .count = 255, .ellipsis = false },
        .{ .count = 256, .ellipsis = false },
        .{ .count = 257, .ellipsis = true },
    };
    for (cases) |case| {
        const text = try arena.alloc(u8, case.count);
        @memset(text, 'a');
        const source = try std.fmt.allocPrint(arena, "let s = \"{s}\"\nassert s == \"b\"\n", .{text});
        const ran = try runCounted(arena, source, &.{});
        try testing.expectEqual(@as(u8, 3), ran.status);
        const expected = try std.fmt.allocPrint(arena, "left: \"{s}\"{s}\nright: \"b\"\n", .{
            text[0..@min(case.count, 256)],
            if (case.ellipsis) "…" else "",
        });
        try testing.expect(std.mem.indexOf(u8, ran.stderr, expected) != null);
    }
    const ran = try runCounted(arena, "let s = {a: [[[1]]], b: [1, 2, 3, 4, 5, 6, 7, 8, 9]}\nassert s == {a: [[[2]]], b: [1]}\n", &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "left: {a: [[List]], b: [1, 2, 3, 4, 5, 6, 7, 8, …]}\n") != null);
}

test "inferred applications Rust accepts but zxsh does not model are refused" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{
        // A guarded field whose type differs from the other branch.
        "pure sel(value) { if value != null { value.x } else { 0 } }\nlet v = {x: \"s\"}\nprint ${sel(v)}\n",
        // A live stream supplying the source of an inferred reduce-by.
        "stream items(a: Int, b: Int) { yield a; yield b }\npure total(values) { values |> reduce-by(sum: true) { |value| {key: \"all\", value: value} } }\nlet t = total(items(1, 2))\n",
        // A NonEmpty map value cannot be replaced through verified IR.
        "let a: Map[NonEmpty[Int]] = {x: [1]}\nlet b = a.set(\"y\", [5])\nprint ${b.len()}\n",
    }) |source| try expectRefusedSource(arena, source);
}

test "pattern tests reject alternation and misplaced list rests with Rust's codes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_][]const u8{
        "let xs = [1, 2, 3]\nif let [a, ..rest, b] = xs { print $a }\n",
        "let xs = [1, 2, 3]\nif let [a, .., b] = xs { print $a }\n",
        "let xs = [1, 2, 3]\nif let [a, ..r, ..s] = xs { print $a }\n",
    }) |source| try expectFirstCode(arena, source, "parse.list-pattern-rest");
    for ([_][]const u8{
        "enum Shape { Pair(Int, Int), Empty }\nlet a: Shape = Shape.Empty\nif a is Pair(1, _) | Empty { print \"x\" }\n",
        "let r: Result[Int] = Ok(1)\nlet q = r is Ok(_) | Err(_)\n",
    }) |source| {
        const result = try zxsh.prepare(arena, "alternation.xsh", source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqual(@as(usize, 1), result.rejected.diagnostics.len);
        try testing.expectEqualStrings("parse.pattern-test-alternation", result.rejected.diagnostics[0].code);
    }
}

test "rejected programs report one diagnostic per Rust diagnostic" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const cases = [_]struct { source: []const u8, code: []const u8, count: usize }{
        // A nullable local assigned two different types.
        .{ .source = "pure f(flag: Bool) {\n  var found = null\n  if flag { found = \"x\" }\n  found = 3\n  found\n}\nprint \"unreached\"\n", .code = "check.type-mismatch", .count = 1 },
        // An annotated record destructuring from a mismatched literal.
        .{ .source = "type Holder = {maybe: Int?, label: Str}\nlet {maybe, label}: Holder = {maybe: \"x\", label: \"value\"}\n", .code = "check.type-mismatch", .count = 2 },
        // An unchecked Any in Path membership is a dynamic boundary.
        .{ .source = "let a: Any = \"a\"\nlet r = a in p\"/a\"\n", .code = "check.dynamic-boundary", .count = 1 },
        .{ .source = "let a: Any = \"a\"\nlet r = a in env.PATH\n", .code = "check.dynamic-boundary", .count = 1 },
        .{ .source = "let a: List[Any] = [7]\nlet r: List[Int] = a\n", .code = "check.dynamic-boundary", .count = 1 },
        .{ .source = "let a: Map[Any] = {count: 7}\nlet r: Map[Int] = a\n", .code = "check.dynamic-boundary", .count = 1 },
        .{ .source = "let a: Any = {}\nlet r: Record = a.require()?\n", .code = "check.require-target", .count = 1 },
    };
    for (cases) |case| {
        const result = try zxsh.prepare(arena, "rejected.xsh", case.source, .run);
        try testing.expect(result == .rejected);
        try testing.expectEqual(case.count, result.rejected.diagnostics.len);
        try testing.expectEqualStrings(case.code, result.rejected.diagnostics[0].code);
    }
}

test "list membership compares dynamic needles without requiring a schema" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let found: Any = 7
        \\let absent: Any = "7"
        \\assert found in [7]
        \\assert absent not in [7]
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "byte comprehensions and list growth do not allocate a list for each element" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    for ([_]bool{ false, true }) |growth| {
        var previous: ?zxsh.eval.Stats = null;
        for ([_]u32{ 64, 512, 4096 }) |size| {
            const source = if (growth)
                try std.fmt.allocPrint(arena, "var chunks: List[Bytes] = []\nfor _ in range({d}) {{ chunks += [b\"a\"] }}\nassert bytes.concat(chunks).len() == {d}\n", .{ size, size })
            else
                try std.fmt.allocPrint(arena, "let chunks = [b\"a\" for _ in range({d})]\nassert bytes.concat(chunks).len() == {d}\n", .{ size, size });
            const ran = try runCounted(arena, source, &.{});
            try testing.expectEqual(@as(u8, 0), ran.status);
            try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
            if (previous) |small| {
                try testing.expect(ran.stats.allocations < small.allocations + 64);
                try testing.expect(ran.stats.allocated_bytes < small.allocated_bytes * 12);
            }
            previous = ran.stats;
        }
    }
}

test "the GNU cut boundary fits in a script test deadline" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const outcomes = try runScriptTests(state.allocator(),
        \\proc repeated(value: Bytes, count: Int) -> Bytes { bytes.concat([value for _ in range(count)]) }
        \\test boundary {
        \\  let boundary = within 30s { repeated(b"a", 262143) }?
        \\  assert boundary.len() == 262143
        \\  assert boundary.slice(262142, length: 1) == b"a"
        \\}
        \\
    , ".", .zero);
    try testing.expectEqual(@as(usize, 1), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
}

test "nested xsht tests defer argument handling to the child tool" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { source: []const u8, message: []const u8 }{
        .{ .source = "run xsht profile --json report.json f.xsh\n", .message = "a nested `xsht profile` command is not supported by zxsh yet" },
        .{ .source = "let out = run.text xsht profile f.xsh\n", .message = "a nested `xsht profile` command is not supported by zxsh yet" },
    };
    for (cases) |case| switch (try zxsh.prepare(arena, "t.xsh", case.source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expectEqualStrings(case.message, r.diagnostics[0].message);
        },
    };
    for ([_][]const u8{
        "let out = run.capture --text xsht check f.xsh\n",
        "run xsht trace --raw f.xsh\n",
        "let out = run.capture --text xsht test --help\n",
        "let out = run.capture --text xsht test --list test_name\n",
        "let out = run.capture --text xsht test --list-json --exact tests/main.xsh::test_name\n",
        "let out = run.capture --text \"xsht\" test --cov tests\n",
        "run xsht test\n",
        "run xsht test test_name\n",
        "run xsht test \"--filter=f.xsh\"\n",
        "run xsht test a.xsh b.xsh\n",
        "let file = \"a.xsh\"\nrun xsht test $file\n",
        "run xsht test --exact tests/main.xsh::test_name\n",
        "let out = run.capture --text \"xsht\" test \"tests/example.xsh\"\n",
    }) |source| switch (try zxsh.prepare(arena, "t.xsh", source, .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    };
}

test "TOML calendar values decode as strings" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let text = "date = 2026-10-26\nlocal = 1979-05-27 07:32:00\nclock = 07:32:00.1200\noffset = [1979-05-27T07:32:00+00:00, 1979-05-27t07:32:00z]\n"
        \\print (json.encode(toml.decode(text)?)?)
        \\test.error_kind(toml.decode("x = inf\n"), "CodecError.Overflow")
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("{\"clock\":\"07:32:00.12\",\"date\":\"2026-10-26\",\"local\":\"1979-05-27T07:32:00\",\"offset\":[\"1979-05-27T07:32:00+00:00\",\"1979-05-27T07:32:00Z\"]}\n", ran.stdout);
}

test "codec encode diagnoses both a positional source and its invalid type" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source = "print (codec.encode(\"json\", 1, 2)?)\n";
    const result = try zxsh.prepare(state.allocator(), "codec.xsh", source, .run);
    try testing.expect(result == .rejected);
    const diagnostics = result.rejected.diagnostics;
    try testing.expectEqual(@as(usize, 2), diagnostics.len);
    try testing.expectEqualStrings("check.named-arg", diagnostics[0].code);
    try testing.expectEqualStrings("check.type-mismatch", diagnostics[1].code);
    try testing.expectEqualStrings("expected Str?, found Int", diagnostics[1].label);
    for (diagnostics) |diag| try testing.expectEqualStrings("2", source[diag.span.start..diag.span.end]);
}

test "codec encode source preserves TOML spelling and supports edits" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let source = "# Fleet\nexpires = 2027-01-31 # Date\n\n[repos.\"example.org\"] # Owner\n# Managed\nzebra = ['lib', \"#literal\"] # Tags\nalpha = ['cli']\n\n# Last line\n"
        \\let original = codec.decode("toml", source)?
        \\assert codec.encode("toml", original, source:)? == source
        \\let updated = {expires: "2027-01-31", repos: {"example.org": {zebra: ["lib", "#new"], beta: ["test"]}}}
        \\let encoded = codec.encode("toml", updated, source:)?
        \\assert encoded == "# Fleet\nexpires = 2027-01-31 # Date\n\n[repos.\"example.org\"] # Owner\n# Managed\nzebra = ['lib', \"#new\"] # Tags\nbeta = [\"test\"]\n\n# Last line\n"
        \\assert json.encode(toml.decode(encoded)?)? == json.encode(updated)?
        \\assert toml.encode(updated, source:)? == encoded
        \\assert codec.encode("toml", updated, source: null)? == toml.encode(updated)?
        \\test.error_kind(codec.encode("json", updated, source:), "CodecError.UnsupportedFormat")?
        \\test.error_kind(toml.encode(updated, source: "bad = ["), "CodecError.Syntax")?
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "typed lexical codecs convert only schema-selected leaves" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try runCounted(state.allocator(),
        \\type Service = {name: Str, port: UInt, active: Bool, ratio: Float, label: Str?}
        \\type Row = {port: Int, name: Str}
        \\type Port = {port: Int}
        \\let text = "name=007\nport=8080\nactive=true\nratio=2.5e-1\nlabel=\n"
        \\let service = codec.decode_as(format: "ini", text: text, Service)?
        \\assert service.name == "007"
        \\assert service.port == 8080
        \\assert service.active
        \\assert service.ratio == 0.25
        \\assert service.label == null
        \\let rows = codec.decode_as("tsv", "port\tname\n17\t001\n", List[Row])?
        \\assert rows[0].port == 17
        \\assert rows[0].name == "001"
        \\let exact = codec.decode_as("ini", "port=007", Map[Str, Union[Int, Str]])?
        \\assert exact["port"] is Str
        \\test.error_kind(codec.decode_as("ini", "port=7", Map[Str, Union[Int, Float]]), "CodecError.Schema")?
        \\test.error_kind(codec.decode_as("ini", "port=no", Port), "CodecError.Schema")?
        \\test.error_kind(codec.decode_as("json", "17", Int), "CodecError.UnsupportedFormat")?
        \\let root = fs.tempdir()?
        \\defer root.close()?
        \\let path = fp"{root.host_path()?}/service.ini"
        \\path.write(text)
        \\assert codec.read_as("ini", path, Service)?.port == 8080
        \\
    , &.{});
    try testing.expectEqualStrings("", result.stderr);
    try testing.expectEqual(@as(u8, 0), result.status);
}

test "list patterns around codec error variants remain unsupported" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const refused = "if let [Err(CodecError.Encoding {input_path: actual, ..})] = [csv.read(p\"x.csv\")] {\n  print \"no\"\n}\n";
    switch (try zxsh.prepare(arena, "t.xsh", refused, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqualStrings("zxsh.unsupported", r.diagnostics[0].code);
            try testing.expectEqualStrings("this list pattern binding is not supported by zxsh yet", r.diagnostics[0].message);
        },
    }
    switch (try zxsh.prepare(arena, "t.xsh", "if let Err(e) = csv.read(p\"x.csv\") {\n  print $e.message\n}\n", .run)) {
        .program => {},
        .rejected => return error.TestUnexpectedResult,
    }
}

test "guarded returns join a process probe tail into an inferred Result" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc probe(pid: Int) [process, error] {
        \\  return process.kill(pid, "0") when pid > 0
        \\  process.kill_group(0 - pid, "0")
        \\}
        \\probe(process.current_pid()?)?
        \\assert probe(2147483647) is Err(_)
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
}

test "guard let binds and collects a directory stream only after success" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child", .data = "" });
    const arena = state.allocator();
    const directory = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const ran = try runCounted(arena,
        \\proc entries(dir: Path) [fs, error] -> Int {
        \\  guard let children = fs.children(dir, stat: false) else { |failure|
        \\    assert failure.errno != null
        \\    return -1
        \\  }
        \\  children.collect().len()
        \\}
        \\let dir = env.get("CHILDREN_DIR")? as Path
        \\assert entries(dir) == 1
        \\assert entries(fp"{dir}/missing") == -1
    , &.{.{ "CHILDREN_DIR", directory }});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
}

test "qualified sort key callbacks keep ties stable and propagate invalid schemas" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\let rows = """{"i":2,"name":"c"}
        \\{"i":1,"name":"a"}
        \\{"i":1,"name":"b"}
        \\"""
        \\|> json.lines
        \\|> sort-by json.get(., ["i"])?
    ;
    const ran = try runCounted(arena, source ++ ".require(Int)?\n" ++
        \\for row in rows { print ${json.get(row, ["name"])?.require(Str)?} }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("a\nb\nc\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try expectFirstCode(arena, source ++ "\n", "check.dynamic-boundary");
    const failed = try runCounted(arena,
        \\let rows = """{"i":2}
        \\{"i":"bad"}
        \\"""
        \\|> json.lines
        \\|> sort-by json.get(., ["i"])?.require(Int)?
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), failed.status);
    try testing.expect(std.mem.indexOf(u8, failed.stderr, "expected Int, found Str") != null);
    try testing.expectEqual(@as(u64, 0), failed.stats.live_bytes);
}

test "pipeline reduction postfix, conditional fold and eager list drop retain item types" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let low = [3, 1, 2] |> reduce-by(min: true, jobs: 2) { |n| {key: "all", value: n} }.get("all") ?? -1
        \\print $low
        \\let total = [1, 2, 3] |> fold(0) { |acc, n|
        \\  var next = acc
        \\  if n > 1 { next = next + n }
        \\  if n > 1 { next } else { if n == 1 { acc } else { 0 } }
        \\}
        \\print $total
        \\print ${"one\ntwo\n".lines() |> drop(1) |> first()?}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("1\n5\ntwo\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try expectFirstCode(state.allocator(),
        \\var visits = 0
        \\let result = [1, 2, 3] |> map { |i| visits += 1; i } |> drop(1) |> first()?
        \\print $result $visits
        \\
    , "zxsh.unsupported");
}

test "parallel file mapping and nested path streams close each cursor" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "f", .data = "one\ntwo\n" });
    const arena = state.allocator();
    const directory = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const ran = try runCounted(arena,
        \\let dir = env.get("DIR")? as Path
        \\let rows = fs.files(dir) |> par-map(jobs: 2) { |entry| [entry.name] } |> flat-map { |paths| paths }
        \\print ${rows[0]}
        \\proc read() [fs, env, io, error] {
        \\  let root = env.get("DIR")? as Path
        \\  let file = fp"{root}/f"
        \\  let lines = [file, file] |> flat-map { |path| path.lines()? }
        \\  for text in lines { print $text }
        \\}
        \\read()
        \\
    , &.{.{ "DIR", directory }});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("f\none\ntwo\none\ntwo\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "sort-by collects an inline walk stream before sorting" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a.txt", .data = "" });
    try tmp.dir.createDir(testing.io, "b", .default_dir);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "b/c.txt", .data = "" });
    const arena = state.allocator();
    const directory = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const expected = try std.fmt.allocPrint(arena, "{s}|{s}/a.txt|{s}/b|{s}/b/c.txt", .{ directory, directory, directory, directory });
    const ran = try runCounted(arena,
        \\let dir = env.get("WALK_DIR")? as Path
        \\let items = fs.walk(dir)? |> sort-by .path
        \\let paths = collect {
        \\  for entry in items { yield entry.path.display() }
        \\}
        \\print ${paths.join("|")}
        \\
    , &.{.{ "WALK_DIR", directory }});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}\n", .{expected}), ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "exists honours follow_symlinks" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "real.txt", .data = "hello" });
    try tmp.dir.symLink(testing.io, "real.txt", "link.txt", .{});
    try tmp.dir.symLink(testing.io, "nope.txt", "dangling.txt", .{});
    const arena = state.allocator();
    const directory = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const ran = try runCounted(arena,
        \\let dir = env.get("EXISTS_DIR")? as Path
        \\let dangling = fp"{dir}/dangling.txt"
        \\let link = fp"{dir}/link.txt"
        \\print ${dangling.exists() ?? false}
        \\print ${dangling.exists(follow_symlinks: false) ?? false}
        \\print ${link.exists(follow_symlinks: false) ?? false}
        \\let follow = false
        \\print ${dangling.exists(follow_symlinks: follow) ?? false}
        \\
    , &.{.{ "EXISTS_DIR", directory }});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("false\ntrue\ntrue\ntrue\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
    try expectDiagnostic(arena, "print ${p\"x\".is_dir(follow_symlinks: false) ?? false}\n", "check.arity");
}

test "wider records fit narrower structural schemas but literals stay strict" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const source =
        \\type Small = {a: Int}
        \\pure f(s: Small) -> Int { s.a }
        \\let big = {a: 1, b: 2}
        \\print ${f(big)}
        \\
    ;
    const program = try prepared(arena, source);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const status = try zxsh.eval.run(arena, .{
        .gpa = testing.allocator,
        .io = testing.io,
        .out = &out.writer,
        .err = &err.writer,
        .executable = "zxsh",
        .args = &.{},
        .env = &empty_env,
        .source = try zxsh.Source.init(arena, "t.xsh", source),
    }, program);
    try testing.expectEqual(@as(u8, 0), status);
    try testing.expectEqualStrings("1\n", out.written());
    try testing.expectEqualStrings("", err.written());
    try expectDiagnostic(arena, "type Small = {a: Int}\nlet x: Small = {a: 1, b: 2}\n", "check.schema-field");
    try expectDiagnostic(arena, "type Small = {a: Int}\npure f(s: Small) -> Int { s.a }\nprint ${f({a: 1, b: 2})}\n", "check.schema-field");
}

test "an inferred proc completes through an if whose branches end in fallible calls" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\proc note(flag: Bool, text: Str) [io, error] {
        \\  if flag {
        \\    io.write_stderr(text)
        \\    io.flush_stderr()
        \\  } else { io.write_stderr(text) }
        \\}
        \\proc main() {
        \\  note(true, "hi\n")
        \\  note(false, "yo\n")
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expectEqualStrings("hi\nyo\n", ran.stderr);
}

test "directory locks contend on the directory and refuse symlink leaves" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test directory_lock { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let held = fs.lock(dir)?
        \\  assert fs.lock(dir, nonblocking: true) is Err(_)
        \\  fs.unlock(held)
        \\  assert fs.lock(dir, nonblocking: true) is Ok(_)
        \\  let link = fp"{dir}/link"
        \\  link.symlink(to: dir)?
        \\  test.error_kind(fs.lock(link, nonblocking: true), "fs-lock")?
        \\  test.error_kind(fs.lock(fp"{link}/", nonblocking: true), "fs-lock")?
        \\}
        \\
    , root, .zero);
    try testing.expectEqual(@as(usize, 1), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
}

test "rooted atomic replacement and file sync accept both durability levels" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const outcomes = try runScriptTests(arena,
        \\test atomic_replace { |ctx|
        \\  let dir = test.temp_dir(ctx)?
        \\  let root = fs.open_root(dir)?
        \\  root.write_atomic(p"result", "first", durability: .Barrier)?
        \\  root.fsync(p"result", durability: .Barrier)?
        \\  root.write_atomic(p"result", b"second", mode: 0o600, durability: .Full)?
        \\  fs.fsync(fp"{dir}/result", durability: .Full)?
        \\  assert root.read_text(p"result")? == "second"
        \\}
        \\
    , root, .zero);
    try testing.expectEqual(@as(usize, 1), outcomes.len);
    try testing.expect(outcomes[0] == .passed);
}

test "nominal propagation preserves the inferred result of an explicit success" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const nested =
        \\proc nested() {
        \\  let _ = codec.encode("json", {key: 1})?
        \\  Ok(Ok())
        \\}
        \\
    ;
    const ran = try runCounted(arena, nested ++
        \\proc setup() {
        \\  let _ = codec.encode("json", {key: 1})?
        \\  Ok()
        \\}
        \\proc chosen(text: Str) {
        \\  let _ = codec.decode("json", text)?
        \\  Ok(7)
        \\}
        \\setup()
        \\let value: Result[Int, Error] = chosen("1")
        \\print ${value?}
        \\print f"{chosen("[") is Err(_)}"
        \\let inner: Result[Unit, Error] = nested()?
        \\print f"{inner is Ok(_)}"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("7\ntrue\ntrue\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try expectFirstCode(arena, nested ++ "nested()\n", "check.ignored-result");
}

test "an inferred proc with propagated errors returns a unit Result" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const result = try zxsh.prepare(arena, "inferred-proc.xsh",
        \\proc create(base: Path) [fs, error] {
        \\  let root = fs.open_root(base)?
        \\  root.mkdir(p"x")?
        \\}
        \\let wrong: Int = create(p"/tmp")
        \\
    , .run);
    switch (result) {
        .program => return error.TestUnexpectedResult,
        .rejected => |rejected| {
            try testing.expectEqual(@as(usize, 1), rejected.diagnostics.len);
            try testing.expectEqualStrings("check.type-mismatch", rejected.diagnostics[0].code);
            try testing.expectEqualStrings("expected Int, found Result[Unit, Error]", rejected.diagnostics[0].label);
        },
    }
    const ran = try runCounted(arena,
        \\proc guarded() [error] {
        \\  let _ = error.fail("boom")?
        \\}
        \\match guarded() {
        \\  Ok(_) => print "ok"
        \\  Err(problem) => print $problem.message
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("boom\n", ran.stdout);
}

test "guard let observes path failures with the same errno as explicit matches" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc make(directory: Path) [fs] -> Int {
        \\  guard let _ = directory.mkdir() else { |problem| return problem.errno ?? -1 }
        \\  0
        \\}
        \\proc put(file: Path) [fs] -> Int {
        \\  guard let _ = file.write_atomic("safe") else { |problem| return problem.errno ?? -1 }
        \\  0
        \\}
        \\proc plain(file: Path) [fs] -> Int {
        \\  guard let _ = file.write("value") else { |problem| return problem.errno ?? -1 }
        \\  0
        \\}
        \\proc explicit(file: Path) [fs] -> Int {
        \\  if let Err(problem) = file.write_atomic("ok") { return problem.errno ?? -1 }
        \\  0
        \\}
        \\tempdir dir {
        \\  let folder = fp"{dir}/sub"
        \\  let file = fp"{dir}/sub/file"
        \\  print (put(file)) (plain(file)) (explicit(file))
        \\  print (make(folder)) (make(folder))
        \\  print (put(file))
        \\  assert file.read_text()? == "safe"
        \\  print (plain(file))
        \\  assert file.read_text()? == "value"
        \\  print (explicit(file))
        \\  assert file.read_text()? == "ok"
        \\  print (make(file))
        \\}?
        \\print "done"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("-1 2 -1\n0 0\n0\n0\n0\n17\ndone\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "guard let observes only checked filesystem results and still requires fs" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const cases = [_]struct { source: []const u8, code: []const u8 }{
        .{ .source = "proc make(dir: Path) [] -> Bool {\n  guard let _ = dir.mkdir() else { return false }\n  true\n}\n", .code = "check.effect-violation" },
        .{ .source = "proc make(dir: Path) [fs] -> Bool {\n  dir.mkdir()\n  true\n}\n", .code = "check.effect-violation" },
        .{ .source = "proc make(dir: Path) [fs] -> Bool {\n  guard let _ = (dir.mkdir()) else { return false }\n  true\n}\n", .code = "check.redundant-parens" },
        .{ .source = "proc noop() [] -> Unit { return }\nproc nope() [] -> Bool {\n  guard let _ = noop() else { return false }\n  true\n}\n", .code = "check.guard-binding" },
    };
    for (cases) |case| switch (try zxsh.prepare(arena, "guard.xsh", case.source, .run)) {
        .program => return error.TestUnexpectedResult,
        .rejected => |r| {
            try testing.expectEqual(@as(usize, 1), r.diagnostics.len);
            try testing.expectEqualStrings(case.code, r.diagnostics[0].code);
        },
    };
}

test "a Path write result survives an if-expression branch tail" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\tempdir dir {
        \\  let target = fp"{dir}/target"
        \\  let written = if true { target.write("x") } else { target.write_atomic("x") }
        \\  assert written is Ok(_)
        \\  let content = target.read_text()?
        \\  assert content == "x"
        \\}?
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "FsRoot tempdir and rooted install round-trip through a parent rename" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\tempdir dir {
        \\  let source = fs.open_root(fp"{dir}")?
        \\  source.write(p"payload", "abc")
        \\  let work = source.tempdir(prefix: "work-")?
        \\  let digest = fs.root_install_file_sha256(source, p"payload", work, p"out/payload", 0o640)?
        \\  assert digest.hex() == hash.sha256(b"abc").hex()
        \\  assert work.read_text(p"out/payload")? == "abc"
        \\  assert work.metadata(p"out/payload")?.mode % 512 == 0o640
        \\  assert source.exists(p"payload", follow_symlinks: false)?
        \\  work.close()
        \\  assert (source.children(p".")?.children |> count()) == 1
        \\}?
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "an optional receiver skips a host method call and its arguments when absent" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\proc failing_path() [error] -> RelPath {
        \\  error.fail("must stay lazy")
        \\  p"data"
        \\}
        \\proc main() [fs, error] {
        \\  let absent: FsRoot? = null
        \\  assert absent?.read_bytes(failing_path()) == null
        \\  let present: FsRoot? = fs.tempdir()?
        \\  defer present.require(FsRoot)?.close()
        \\  let found = present?.exists(p".") ?? Ok(false)
        \\  assert found == Ok(true)
        \\  print "ok"
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqualStrings("ok\n", ran.stdout);
}

test "Path ends_with and Str parse_uint_positive match component and positivity rules" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\proc main() {
        \\  assert p"a/b".ends_with("b")
        \\  assert p"a/b".ends_with("a/b")
        \\  assert ! p"a/b".ends_with("a")
        \\  assert p"/a/b".ends_with("a/b")
        \\  assert ! p"/a/b".ends_with("/b")
        \\  assert "42".parse_uint_positive()? == 42
        \\  assert " 42 ".parse_uint_positive()? == 42
        \\  assert "0".parse_uint_positive() is Err(_)
        \\  assert "+42".parse_uint_positive() is Err(_)
        \\  print "ok"
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqualStrings("ok\n", ran.stdout);
}

test "Path read_prefix returns at most count bytes and rejects a negative count" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\tempdir dir {
        \\  let file = fp"{dir}/f"
        \\  file.write("abcdef")?
        \\  assert file.read_prefix(3)? == b"abc"
        \\  assert file.read_prefix(100)? == b"abcdef"
        \\  assert file.read_prefix(0)? == b""
        \\  assert file.read_prefix(-1) is Err(_)
        \\}?
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "integer pipelines visit ranges without materializing the source" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const p = try prepared(arena,
        \\let n = range(4000000000) |> map { |i| i * 2 + 1 } |> where { |v| v % 3 != 0 } |> reduce(0) { |t, v| t + v }
        \\print $n
        \\
    );
    for (p.code) |inst| try testing.expect(inst.op != .list_range);
    const ran = try runCounted(arena,
        \\let n = range(5, 1) |> map { |i| i * 2 } |> where { |v| v != 6 } |> reduce(0) { |t, v| t + v }
        \\print $n
        \\
    , &.{});
    try testing.expectEqualStrings("22\n", ran.stdout);
}

test "a count suffix ends map and where pipelines over lists and ranges" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const ran = try runCounted(arena_state.allocator(),
        \\proc main() {
        \\  print ${[1, 2, 3, 4] |> map { |i| i * 3 } |> count}
        \\  print ${[1, 2, 3, 4] |> where { |i| i % 2 == 0 } |> count}
        \\  print ${range(1000) |> map { |i| i * 3 } |> where { |i| i % 2 == 0 } |> count}
        \\}
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqualStrings("4\n2\n500\n", ran.stdout);
}

test "ProcessEntry names the process.list record shape" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\proc main() [process, error] {
        \\  let rows: List[ProcessEntry] = process.list()?
        \\  print ${rows[0].pid} ${rows[0].start_time_ms} ${rows[0].command}
        \\}
        \\
    ;
    _ = try prepared(arena, source);
}

test "empty paths are absent and recursive removal does not follow symlinks" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const arena = state.allocator();
    const directory = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    var deep: [309]u8 = undefined;
    @memcpy(deep[0..5], "tree/");
    for (0..150) |depth| @memcpy(deep[5 + depth * 2 ..][0..2], "d/");
    @memcpy(deep[305..], "leaf");
    try tmp.dir.createDirPath(testing.io, &deep);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = try std.fs.path.join(arena, &.{ &deep, "file" }), .data = "" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "outside", .data = "" });
    try tmp.dir.symLink(testing.io, "../outside", "tree/link", .{});
    const ran = try runCounted(arena,
        \\let empty = "" as Path
        \\assert fs.stat(empty) is Err(is NotFound)
        \\assert empty.remove(missing_ok: false) is Err(is NotFound)
        \\empty.remove()?
        \\assert fs.stat(p".") is Ok(_)
        \\let dir = env.get("RM_DIR")? as Path
        \\fp"{dir}/tree".remove()?
    , &.{.{ "RM_DIR", directory }});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectError(error.FileNotFound, tmp.dir.access(testing.io, "tree", .{}));
    try tmp.dir.access(testing.io, "outside", .{});
}

test "guard let unwraps a stored directory stream result and binds its error" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "child", .data = "" });
    const arena = state.allocator();
    const directory = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const ran = try runCounted(arena,
        \\proc entries(dir: Path) [fs, error] -> Int {
        \\  let opened = fs.children(dir, stat: false)
        \\  guard let children = opened else { |failure|
        \\    assert failure.errno != null
        \\    return -1
        \\  }
        \\  children.collect().len()
        \\}
        \\let dir = env.get("CHILDREN_DIR")? as Path
        \\assert entries(dir) == 1
        \\assert entries(fp"{dir}/missing") == -1
    , &.{.{ "CHILDREN_DIR", directory }});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("", ran.stderr);
}

test "UnixPty names the open_pty result record" {
    if (@import("builtin").os.tag != .linux and @import("builtin").os.tag != .macos) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let pair: UnixPty = unix.open_pty()?
        \\assert pair.master != pair.replica
        \\unix.close_fd(pair.replica)?
        \\unix.close_fd(pair.master)?
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Path.starts_with, Error? null check, and inferred match-tail proc Result" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\proc has_err(e: Error?) -> Bool {
        \\  e != null
        \\}
        \\proc fallback(r: Result[Int]) {
        \\  match r {
        \\    Ok(v) => Ok(v)
        \\    Err(e) => Err(e)
        \\  }
        \\}
        \\print (p"/a/b/c".starts_with(p"/a/b"))
        \\print (p"/a/bc".starts_with(p"/a/b"))
        \\let a = has_err(null)
        \\let b = match p"/nonexistent-zxsh-test-path".read_bytes() {
        \\  Ok(_) => false
        \\  Err(e) => has_err(e)
        \\}
        \\let c = fallback(Ok(42))?
        \\print "${a} ${b} ${c}"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("true\nfalse\nfalse true 42\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "in-place list and map updates preserve aliasing and index large maps" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\var a = [1, 2, 3]
        \\let alias_a = a
        \\a[1] = 20
        \\a = a + [4]
        \\var m: Map[Str, Int] = {}
        \\var i = 0
        \\while i < 64 {
        \\  m[f"k{i}"] = i
        \\  i = i + 1
        \\}
        \\let alias_m = m
        \\m["k10"] = 999
        \\m["k64"] = 64
        \\print "${alias_a[1]} ${alias_a.len()} ${a[1]} ${a.len()}"
        \\print "${alias_m["k10"]} ${alias_m.len()} ${m["k10"]} ${m["k64"]} ${m.len()}"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("2 3 20 4\n10 64 999 64 65\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "Linux procfs zero-sized virtual files and mount_for work" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let ver = p"/proc/version".read_bytes()?
        \\let m = fs.mount_for(p"/")?
        \\print "${ver.len() > 0} ${m.mounted_on == p"/"}"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("true true\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "Linux path resolution rejects a procfs pipe descriptor as a filesystem path" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var fds: [2]std.posix.fd_t = undefined;
    try testing.expectEqual(@as(c_int, 0), std.c.pipe(&fds));
    defer _ = std.c.close(fds[0]);
    defer _ = std.c.close(fds[1]);
    const ran = try runCounted(arena, try std.fmt.allocPrint(arena,
        \\let fd_path = p"/proc/self/fd/{d}"
        \\assert fs.stat(fd_path, follow_symlinks: true)?.kind == "fifo"
        \\if let Err(failure) = fd_path.resolve() {{
        \\  assert failure.errno == 2
        \\}} else {{ assert false }}
        \\
    , .{fds[0]}), &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux process.list and linux.run_in_namespaces work" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let me = process.current_pid()?
        \\let found = process.list()? |> where { |row| row.pid == me } |> count()
        \\let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "exit 7"])
        \\let st = linux.run_in_namespaces(plan)?
        \\print "${found == 1} ${st.exit_code()?}"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("true 7\n", ran.stdout);
    try testing.expectEqualStrings("", ran.stderr);
}

test "Linux privileges reports ordered capability sets" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let state = linux.privileges()?
        \\assert state.last_capability >= 0 and state.last_capability < 64
        \\for numbers in [state.effective, state.permitted, state.inheritable, state.bounding, state.ambient] {
        \\  var previous = -1
        \\  for number in numbers {
        \\    assert number > previous and number <= state.last_capability
        \\    previous = number
        \\  }
        \\}
        \\for number in state.effective { assert number in state.permitted }
        \\for number in state.ambient { assert number in state.permitted and number in state.inheritable }
        \\assert state.parent_death_signal >= 0
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux drop bounding capability validates its range and preserves errno" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let state = linux.privileges()?
        \\for number in [-1, 64] {
        \\  if let Err(failure) = linux.drop_bounding_capability(number) {
        \\    assert failure.message == "capability must be between 0 and 63"
        \\  } else { assert false }
        \\}
        \\if ! (8 in state.effective) {
        \\  if let Err(failure) = linux.drop_bounding_capability(0) {
        \\    assert failure.errno == 1
        \\  } else { assert false }
        \\}
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux fadvise rejects unseekable descriptors and validates advice first" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let fd = unix.open_fd(p"/dev/null")?
        \\defer unix.close_fd(fd)?
        \\if let Err(failure) = unix.fadvise(fd, 0, 0, "sequential") {
        \\  assert (failure.errno ?? -1) == 29
        \\} else { assert false }
        \\if let Err(failure) = unix.fadvise(fd, 0, 0, "invalid") {
        \\  assert failure.message.ends_with("found `invalid`")
        \\} else { assert false }
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux direct descriptors transfer script bytes using aligned buffers" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "direct", .data = "" });
    const path = try tmp.dir.realPathFileAlloc(testing.io, "direct", arena);
    const name = try arena.dupeSentinel(u8, path, 0);
    const fd = std.c.open(name, .{ .ACCMODE = .WRONLY, .DIRECT = true, .CLOEXEC = true });
    if (fd < 0) return error.SkipZigTest;
    var probe: [4096]u8 align(4096) = @splat(0);
    const count = std.c.write(fd, &probe, probe.len);
    _ = std.c.close(fd);
    if (count != probe.len) return error.SkipZigTest;
    const ran = try runCounted(arena, try std.fmt.allocPrint(arena,
        \\let path = Path("{s}")
        \\let data = bytes.from_ints([i % 251 for i in range(4096)])?
        \\let output = unix.open_fd(path, write: true, flags: ["direct"])?
        \\assert unix.write_fd(output, data)? == 4096
        \\unix.close_fd(output)?
        \\let input = unix.open_fd(path, flags: ["direct"])?
        \\defer unix.close_fd(input)?
        \\assert unix.read_fd(input, 4096)? == data
        \\assert unix.read_fd(input, 4096)? == b""
        \\
    , .{path}), &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "x86-64 CPU features report supported instructions in reference order" {
    const builtin = @import("builtin");
    if (builtin.cpu.arch != .x86_64 or builtin.abi.isAndroid()) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let features = unix.cpu_features()
        \\assert features[features.len() - 1] == "sse2"
        \\assert "avx2" not in features or "avx" in features
        \\assert "avx512" not in features or features[0] == "avx512"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux partition tables roundtrip DOS and GPT images" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const image = try tmp.dir.createFile(testing.io, "disk.img", .{});
    try image.setLength(testing.io, 1024 * 1024);
    image.close(testing.io);
    const path = try tmp.dir.realPathFileAlloc(testing.io, "disk.img", arena);
    const ran = try runCounted(arena, try std.fmt.allocPrint(arena,
        \\let image = Path("{s}")
        \\assert linux.partition_table(image)?.label == "none"
        \\let gpt = {{label: "gpt", id: "f2a074ca-67fe-4e01-ac05-2ec9a50ec34e", sector_size: 512, partitions: [
        \\  {{index: 3, start: 64, end: 127, size: 64, type: "0fc63daf-8483-4772-8e79-3d69d8477de4", uuid: "acaf414d-8078-4367-abc9-85739e525f17", name: "root 🧪"}},
        \\]}}
        \\linux.write_partition_table(image, gpt)?
        \\assert linux.partition_table(image)? == gpt
        \\let dos = {{label: "dos", id: "0x12345678", sector_size: 512, partitions: [
        \\  {{index: 4, start: 64, end: 127, size: 64, type: "83", uuid: "", name: ""}},
        \\]}}
        \\linux.write_partition_table(image, dos)?
        \\assert linux.partition_table(image)? == dos
        \\test.error_kind(linux.write_partition_table(image, {{label: "dos", id: dos.id, sector_size: 512, partitions: [dos.partitions[0], dos.partitions[0]]}}), "linux-write-partition-table")?
        \\assert linux.partition_table(image)? == dos
        \\
    , .{path}), &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux mountpoint observation compares the device and inode with the parent" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "file", .data = "" });
    const file = try tmp.dir.realPathFileAlloc(testing.io, "file", arena);
    const ran = try runCounted(arena, try std.fmt.allocPrint(arena,
        \\assert linux.is_mountpoint(p"/")?
        \\assert ! linux.is_mountpoint(Path("{s}"))?
        \\if let Err(failure) = linux.is_mountpoint(Path("{s}/missing")) {{
        \\  assert (failure.errno ?? -1) == 20
        \\}} else {{ assert false }}
        \\
    , .{ file, file }), &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Linux modinfo reports only ELF .modinfo fields and resolves parameter types" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const section_names = "\x00.shstrtab\x00.modinfo\x00";
    const fields = "license=GPL\x00alias=first\x00parm=count: A count (int)\x00parmtype=count:uint\x00alias=second\x00";
    const names_offset = 64 * 4;
    const fields_offset = names_offset + section_names.len;
    var image: [fields_offset + fields.len + "description=not metadata".len]u8 = @splat(0);
    @memcpy(image[0..7], "\x7fELF\x02\x01\x01");
    std.mem.writeInt(u64, image[40..48], 64, .little);
    std.mem.writeInt(u16, image[58..60], 64, .little);
    std.mem.writeInt(u16, image[60..62], 3, .little);
    std.mem.writeInt(u16, image[62..64], 1, .little);
    std.mem.writeInt(u32, image[128..132], 1, .little);
    std.mem.writeInt(u64, image[152..160], names_offset, .little);
    std.mem.writeInt(u64, image[160..168], section_names.len, .little);
    std.mem.writeInt(u32, image[192..196], 11, .little);
    std.mem.writeInt(u64, image[216..224], fields_offset, .little);
    std.mem.writeInt(u64, image[224..232], fields.len, .little);
    @memcpy(image[names_offset..fields_offset], section_names);
    @memcpy(image[fields_offset..][0..fields.len], fields);
    @memcpy(image[fields_offset + fields.len ..], "description=not metadata");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "demo-module.ko", .data = &image });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "bad.ko", .data = "license=GPL" });
    const path = try tmp.dir.realPathFileAlloc(testing.io, "demo-module.ko", arena);
    const bad = try tmp.dir.realPathFileAlloc(testing.io, "bad.ko", arena);
    const ran = try runCounted(arena, try std.fmt.allocPrint(arena,
        \\let module_path = Path("{s}")
        \\let meta = linux.modinfo(module_path)?
        \\assert meta.filename == module_path and meta.name == "demo_module"
        \\assert meta.description == "" and meta.license == "GPL"
        \\assert meta.fields[1].value == "first" and meta.fields[4].value == "second"
        \\assert meta.params[0].description == "A count"
        \\assert meta.params[0].name == "count" and meta.params[0].type == "uint"
        \\if let Err(failure) = linux.modinfo(Path("{s}")) {{
        \\  assert failure.message == "module is not an ELF image"
        \\}} else {{ assert false }}
        \\
    , .{ path, bad }), &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "Path.write_lines writes a newline for each line and truncates existing contents" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ root, "lines" });
    const absent = try std.fs.path.join(arena, &.{ root, "missing", "lines" });
    const ran = try runCounted(arena,
        \\let absent = env.get("ABSENT_PATH")? as Path
        \\assert absent.write_lines(["alpha"]) is Err(is NotFound)
        \\assert absent.write("alpha\n") is Err(is NotFound)
        \\let path = env.get("LINES_PATH")? as Path
        \\path.write_lines(["alpha", "", "β"])?
        \\assert path.read_text()? == "alpha\n\nβ\n"
        \\let empty: List[Str] = []
        \\path.write_lines(empty)?
        \\assert path.read_bytes()? == b""
    , &.{ .{ "LINES_PATH", path }, .{ "ABSENT_PATH", absent } });
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}

test "lint checks unused exports across the discovered workspace" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(testing.io, "lib", .default_dir);
    try tmp.dir.createDir(testing.io, "tests", .default_dir);
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "xsht-config.ini",
        .data = "module_path = .\ntest_roots = tests\n",
    });
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "lib/helper.xsh",
        .data =
        \\##! Helper module.
        \\## Used by the entry.
        \\export pure used() -> Int { 1 }
        \\
        \\## Used nowhere.
        \\export pure dead() -> Int { 2 }
        \\
        \\## Used only in this module.
        \\export pure own() -> Int { 3 }
        \\pure reads_own() -> Int { own() }
        \\
        \\## Used only by the test.
        \\export const test_only = 4
        \\
        ,
    });
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "main.xsh",
        .data = "use lib.helper as h\nprint h.used()\n",
    });
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "tests/use_helper.xsh",
        .data = "use lib.helper as helper\n\ntest test_limit {\n  assert helper.test_only == 4\n}\n",
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--only", "lint.unused-export", "." },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 1 }, result.term);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "warn[lint.unused-export]: unused export `dead`") != null);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "unused export `used`") == null);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "note[lint.unused-export]: export `own` is used only inside its module") != null);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "note[lint.unused-export]: export `test_only` is used only by tests") != null);
}

test "lint migrates membership and assertion helpers into formatted checked source" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "migration.xsh",
        .data =
        \\proc probe(configured: Str, result: Result[Str], expected: Str) {
        \\  test.eq(configured.contains("menucmd"), false)?
        \\  test.ok(configured.contains("termcmd"))?
        \\  match result {
        \\    Ok(_) => test.fail("unexpected success")?
        \\    Err(problem) => test.contains(
        \\      problem.message,
        \\      f"repeats {expected}",
        \\    )?
        \\  }
        \\  match result {
        \\    Ok(_) => assert true
        \\    Err(problem) => assert problem.message.contains("repeats")
        \\  }
        \\}
        \\
        \\proc streams(mapping: Map[Int], keys: List[Str], names: Set[Str]) {
        \\  assert ! set.has(names, "missing")
        \\  let present = keys |> where mapping.has(.)
        \\  let absent = keys |> where ! mapping.has(.) and ! mapping.has("other")
        \\  let _ = present
        \\  let _ = absent
        \\}
        \\
        ,
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const path = try tmp.dir.realPathFileAlloc(testing.io, "migration.xsh", arena);
    const fixed = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "lint", "--fix", "--only", "lint.prefer-in,lint.core-assert", path },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, fixed.term);
    const formatted = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "fmt", path },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, formatted.term);
    const checked = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "check", path },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, checked.term);
    const migrated = try tmp.dir.readFileAlloc(testing.io, "migration.xsh", arena, .limited(zxsh.max_source_bytes));
    try testing.expect(std.mem.indexOf(u8, migrated, "assert \"menucmd\" in configured == false") != null);
    try testing.expect(std.mem.indexOf(u8, migrated, "assert \"termcmd\" in configured") != null);
    try testing.expect(std.mem.indexOf(u8, migrated, "assert \"missing\" not in names") != null);
    try testing.expect(std.mem.indexOf(u8, migrated, "(.) in mapping") != null);
    try testing.expect(std.mem.indexOf(u8, migrated, "(.) not in mapping") != null);
}

test "list lookup preserves opaque items until a record guard validates them" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Named = {name: Str}
        \\let raw: Any = {extra: 4, name: "demo"}
        \\let items = [raw]
        \\let first = items.get(0)?
        \\if first is Named { print $first.name }
        \\let absent = items.get(1)
        \\assert absent is Err(_)
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("demo\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "opaque Any cannot be used as a concrete collection or receiver" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    for ([_][]const u8{
        "let items: List[Any] = [1]\nlet field = items.get(0)?.name\n",
        "let raw: Any? = [1]\nlet n = raw?.len()\n",
        "let raw: Any = [1]\nlet n = raw[0]\n",
        "let raw: Any = [1]\nlet n = [v for v in raw]\n",
        "let raw: Any = [1]\nlet n = [1] |> zip(raw)\n",
        "let raw: Any = [1]\nlet n = retry [1ms] { raw? }\n",
        "pure keep(v: Any) -> Any { v }\nlet raw: Any = [1]\nlet n = keep(@raw)\n",
        "let raw: Any = \"echo\"\nlet n = process.command_argv(raw, [\"echo\"])\n",
    }) |source| try expectDiagnostic(state.allocator(), source, "check.dynamic-boundary");
}

test "inferred require uses declared return and argument boundaries" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\type Named = {name: Str}
        \\type Wrapper = {item: Named}
        \\proc select(raw: Any, flag: Bool) [error] -> Result[Named] {
        \\  return raw.require()? when flag
        \\  if flag { raw.require()? } else { raw.require()? }
        \\}
        \\pure label(item: Named) -> Str { item.name }
        \\let raw: Any = {name: "demo"}
        \\let block: Named = { raw.require()? }
        \\let many: List[Named] = [raw.require_exact()?]
        \\assert many[0].name == block.name
        \\let wrapped = Wrapper(...{item: raw.require()?})
        \\assert wrapped.item.name == block.name
        \\assert label(...{item: raw.require()?}) == "demo"
        \\assert select(raw, true)?.name == select(raw, false)?.name
        \\assert select(1, false) is Err(_)
        \\let mode: Any = 0o755
        \\assert fs.executable(mode.require()?)
        \\print $block.name
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("demo\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
    try expectDiagnostic(state.allocator(),
        \\error Narrow = Bad(message: Str)
        \\type Row = {name: Str}
        \\proc validate(raw: Any) [error] -> Result[Row, Narrow] { raw.require()? }
        \\
    , "check.try-error");
}

test "map context reaches conditional branches and indexed writes" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\var all: Map[Map[Int]] = {}
        \\for key in ["a", "b"] {
        \\  let empty: Map[Int] = if key == "a" { {} } else { {field: 2} }
        \\  all[key] = {count: empty.len()}
        \\}
        \\print all["a"]["count"]
        \\print all["b"]["count"]
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("0\n1\n", ran.stdout);
    try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
}

test "check accepts inferred require results, nested empty splices, and retry assertions" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "inference.xsh",
        .data =
        \\let empty: List[Str] = [@[@[]], @[]]
        \\pure consume(values: List[Str]) {}
        \\consume(empty)
        \\let raw: Any = Ok(3)
        \\let inner: Result[Int] = raw.require()?
        \\let captured: Result[Int] = try { raw.require()? }
        \\let _ = inner
        \\let _ = captured
        \\proc assertions() [io, error] {
        \\  let retried: Result[Unit] = retry [] { test.eq(1, 1, "retried")? }
        \\  let _ = retried
        \\}
        \\assertions()?
        \\
        ,
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "check", "inference.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
}

test "trace runs proc and module calls and keeps script output on stdout" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "trace.xsh",
        .data =
        \\proc emit() [io, error] {
        \\  print 1
        \\  print json.encode("ok")?
        \\}
        \\emit()?
        \\
        ,
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "trace", "trace.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expectEqualStrings("1\n\"ok\"\n", result.stdout);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "trace summary") != null);
}

test "trace writes empty checked traces but leaves parse errors and refusals unstaged" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "check.xsh", .data = "let n: Int = \"no\"\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "parse.xsh", .data = "let x = (\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "stream.xsh", .data = "stream rows() [] -> Stream[Int] { yield 1 }\nlet source = rows()\n" });
    const summary =
        \\{"event_count":0,"function_calls":[],"hot_commands":[],"script_duration_us":null,"timed_event_count":0,"type":"trace.summary"}
        \\
    ;
    const Case = struct { args: []const []const u8, contents: []const u8, diagnostic: []const u8, status: u8 = 2 };
    for ([_]Case{
        .{ .args = &.{ "--trace-file", "events", "check.xsh" }, .contents = summary, .diagnostic = "err[check.type-mismatch]" },
        .{ .args = &.{ "--raw", "--trace-file", "events", "check.xsh" }, .contents = "", .diagnostic = "err[check.type-mismatch]" },
        .{ .args = &.{"check.xsh"}, .contents = "saved", .diagnostic = summary },
        .{ .args = &.{ "--trace-file", "events", "parse.xsh" }, .contents = "saved", .diagnostic = "err[parse." },
        .{ .args = &.{ "--trace-file", "events", "stream.xsh" }, .contents = "saved", .diagnostic = "err[zxsh.unsupported]" },
        .{ .args = &.{ "--trace-file", "missing/trace", "check.xsh" }, .contents = "saved", .diagnostic = "xsht trace: failed to write trace file", .status = 4 },
    }) |case| {
        const args = try std.mem.concat(arena, []const u8, &.{ &.{ tool, "trace", "--trace-format", "jsonl" }, case.args });
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "events", .data = "saved" });
        const result = try std.process.run(arena, testing.io, .{ .argv = args, .cwd = .{ .dir = tmp.dir } });
        try testing.expectEqual(std.process.Child.Term{ .exited = case.status }, result.term);
        try testing.expectEqualStrings("", result.stdout);
        try testing.expect(std.mem.indexOf(u8, result.stderr, case.diagnostic) != null);
        try testing.expectEqualStrings(case.contents, try tmp.dir.readFileAlloc(testing.io, "events", arena, .limited(1024)));
    }
}

test "trace closes CLI dispatch before propagating help and usage errors" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "entry.xsh",
        .data =
        \\proc main(...argv: List[Str]) [error] {
        \\  let options = cli.parse(argv, {jobs: {kind: "Int", default: 4}})?
        \\  print $options.jobs
        \\}
        ,
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const Event = struct {
        event_id: usize,
        parent_event_id: ?usize,
        depth: usize,
        kind: []const u8,
        api_id: ?[]const u8,
        duration_us: ?u64,
        payload: struct { error_kind: ?[]const u8 = null },
    };
    const Case = struct { arg: []const u8, status: u8, failure: ?[]const u8 };
    for ([_]Case{
        .{ .arg = "--jobs=8", .status = 0, .failure = null },
        .{ .arg = "--help", .status = 0, .failure = "cli-help" },
        .{ .arg = "--jobs=bad", .status = 2, .failure = "cli-parse" },
    }) |case| {
        const result = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "trace", "--raw", "--trace-format", "jsonl", "entry.xsh", "--", case.arg },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = case.status }, result.term);
        if (case.failure == null) try testing.expectEqualStrings("8\n", result.stdout);
        if (case.status == 2) try testing.expectEqualStrings("", result.stdout);
        if (case.failure != null and case.status == 0) try testing.expect(std.mem.startsWith(u8, result.stdout, "usage: command "));
        var events: std.ArrayList(Event) = .empty;
        var lines = std.mem.tokenizeScalar(u8, result.stderr, '\n');
        while (lines.next()) |line| {
            if (line[0] == '{') try events.append(arena, try std.json.parseFromSliceLeaky(Event, arena, line, .{ .ignore_unknown_fields = true }));
        }
        const rows = events.items;
        try testing.expectEqual(@as(usize, if (case.failure == null) 8 else 7), rows.len);
        try testing.expectEqualStrings("proc.enter", rows[1].kind);
        try testing.expectEqualStrings("module.call", rows[2].kind);
        try testing.expectEqualStrings("module.result", rows[3].kind);
        for (rows[2..4]) |event| {
            try testing.expectEqualStrings("module.cli.parse", event.api_id.?);
            try testing.expectEqual(2, event.depth);
        }
        try testing.expectEqual(rows[1].event_id, rows[2].parent_event_id.?);
        try testing.expectEqual(rows[2].event_id, rows[3].parent_event_id.?);
        try testing.expect(rows[3].duration_us != null);
        try testing.expectEqual(rows[1].event_id, rows[4].parent_event_id.?);
        if (case.failure) |kind| {
            try testing.expectEqualStrings("result.propagate", rows[4].kind);
            try testing.expectEqualStrings(kind, rows[4].payload.error_kind.?);
        } else try testing.expectEqualStrings("core.call", rows[4].kind);
        try testing.expectEqualStrings("proc.exit", rows[rows.len - 2].kind);
    }
}

test "verifier rejects trace stages with invalid boundaries, slots or producer" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var p = try entryProgram(arena, &.{.int}, &.{ .{ .op = .const_int, .a = 0, .b = 0 }, .{ .op = .halt, .a = ir.none } }, &.{1});
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, p));
    for ([_]ir.TraceStage{
        .{ .kind = .map, .start = 0, .end = 3, .span = 0 },
        .{ .kind = .map, .start = 0, .end = 1, .span = 1 },
        .{ .kind = .map, .start = 0, .end = 1, .span = 0, .list = 0 },
        .{ .kind = .map, .start = 0, .end = 1, .span = 0, .item = 1, .item_end = 2 },
        .{ .kind = .map, .start = 1, .end = 2, .span = 0, .producer = 0 },
    }) |stage| {
        p.trace_stages = @as(*const [1]ir.TraceStage, @ptrCast(&stage));
        try expectRejected(arena, p, "invalid trace stage metadata");
    }
}

test "trace stage ranges follow the verified function partition" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var p = try prepared(arena, "pure inc(n: Int) -> Int { n + 1 }\nprint (inc(1))\n");
    const boundary = p.functions[1].code.start;
    var stages = [_]ir.TraceStage{
        .{ .kind = .map, .start = 0, .end = boundary, .span = 0 },
        .{ .kind = .where, .start = boundary, .end = p.functions[1].code.end(), .span = 0 },
    };
    p.trace_stages = &stages;
    try testing.expectEqual(verify.Result.ok, try verify.verify(arena, p));
    stages[0].end = stages[1].end;
    try expectRejected(arena, p, "invalid trace stage metadata");
    stages[0].end = boundary;
    std.mem.swap(ir.TraceStage, &stages[0], &stages[1]);
    try expectRejected(arena, p, "invalid trace stage metadata");
}

test "serial stream tracing nests each calls and reports the failing map item" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "stage.xsh", .data =
        \\[1, 2] |> each { |n| print $n }
        \\let xs = ["ok"]
        \\let _ = [0, 1] |> map { |i| xs[i] }
        \\
    });
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "trace", "--raw", "stage.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 3 }, result.term);
    try testing.expectEqualStrings("1\n2\n", result.stdout);
    try testing.expectEqual(2, std.mem.count(u8, result.stderr, "kind=stream.stage.enter"));
    try testing.expectEqual(2, std.mem.count(u8, result.stderr, "kind=stream.stage.exit"));
    try testing.expectEqual(2, std.mem.count(u8, result.stderr, "parent=2 depth=2 kind=core.call"));
    try testing.expectEqual(0, std.mem.count(u8, result.stderr, "kind=parallel."));
    try testing.expectEqual(1, std.mem.count(u8, result.stderr, "kind=stream.item.error"));
    try testing.expect(std.mem.indexOf(u8, result.stderr, "item_index=1 error={kind:b\"index-out-of-range\"") != null);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "stream stage `map` item 1 failed: list index") != null);
}

test "trace closes bounded producers once and pairs parallel jobs" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "bounded.xsh", .data =
        \\proc close() [io] { print "closed" }
        \\stream numbers() [io, error] -> Stream[Int] {
        \\  defer close()
        \\  yield 1
        \\  yield 2
        \\}
        \\proc main() [io, error] {
        \\  let xs = numbers() |> tee { |n| print $n } |> where . > 0 |> take(1) |> collect()
        \\  assert xs == [1]
        \\}
        \\
    });
    const bounded = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "trace", "--raw", "--trace-format", "jsonl", "bounded.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, bounded.term);
    try testing.expectEqualStrings("1\nclosed\n", bounded.stdout);
    try testing.expectEqual(4, std.mem.count(u8, bounded.stderr, "\"kind\":\"stream.stage.enter\""));
    try testing.expectEqual(4, std.mem.count(u8, bounded.stderr, "\"kind\":\"stream.stage.exit\""));
    try testing.expectEqual(1, std.mem.count(u8, bounded.stderr, "\"kind\":\"stream.exit\""));
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "jobs.xsh", .data =
        \\let values = [1, 2, 3] |> par-map(jobs: 3) { |index| index + 1 }
        \\assert values == [2, 3, 4]
        \\
    });
    const jobs = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "trace", "--raw", "jobs.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, jobs.term);
    try testing.expectEqual(3, std.mem.count(u8, jobs.stderr, "kind=parallel.job.start"));
    try testing.expectEqual(3, std.mem.count(u8, jobs.stderr, "kind=parallel.job.end"));
    try testing.expectEqual(2, std.mem.count(u8, jobs.stderr, "item_count=3"));
}

test "producer failure reaches every active stage after cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "count.xsh", .data =
        \\proc close() [io] { print "closed" }
        \\stream numbers() [io, error] -> Stream[Int] {
        \\  defer close()
        \\  yield 1
        \\  yield "bad".parse_int()?
        \\}
        \\proc main() [io, error] {
        \\  let total = numbers() |> map { |n| n + 1 } |> where . > 0 |> count()
        \\  print $total
        \\}
        \\
    });
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "trace", "--raw", "count.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 3 }, result.term);
    try testing.expectEqualStrings("closed\n", result.stdout);
    try testing.expectEqual(0, std.mem.count(u8, result.stderr, "kind=stream.item.error"));
    for ([_][]const u8{ "count", "where", "map" }) |name| {
        const event = try std.fmt.allocPrint(arena, "stage=b\"{s}\" error={{kind:b\"parse-int\"", .{name});
        try testing.expectEqual(1, std.mem.count(u8, result.stderr, event));
    }
}

test "trace brackets cache hits, callback returns and failures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    for ([_][]const u8{
        \\pure identity(value: Str) -> Str { value }
        \\let a = utils.cache(identity, ["same"]).require(Str)?
        \\let b = utils.cache(identity, ["same"]).require(Str)?
        \\assert a == b
        ,
        \\proc failing(value: Int) -> Int { 1 / (value - value) }
        \\let _ = utils.cache(failing, [1])
        ,
    }, 0..) |source, i| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "cache.xsh", .data = source });
        const result = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "trace", "--raw", "--trace-format", "jsonl", "cache.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(i == 0, result.term == .exited and result.term.exited == 0);
        try testing.expectEqual(@as(usize, if (i == 0) 4 else 2), std.mem.count(u8, result.stderr, "\"api_id\":\"module.utils.cache\""));
        const enter = if (i == 0) "\"kind\":\"pure.enter\"" else "\"kind\":\"proc.enter\"";
        const leave = if (i == 0) "\"kind\":\"pure.exit\"" else "\"kind\":\"proc.exit\"";
        try testing.expectEqual(1, std.mem.count(u8, result.stderr, enter));
        try testing.expectEqual(i, std.mem.count(u8, result.stderr, "\"kind\":\"runtime.error\""));
        var offset: usize = 0;
        for ([_][]const u8{ "\"kind\":\"module.call\"", enter, leave, "\"kind\":\"module.result\"" }) |kind| {
            offset = std.mem.indexOfPos(u8, result.stderr, offset, kind) orelse return error.MissingTraceEvent;
        }
    }
}

test "trace pairs planned and checked runs and reports deferred command failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "commands.xsh",
        .data =
        \\let plan = process.command_argv("true", ["true", "two words"])
        \\let status = process.run(plan)?
        \\assert status.success
        \\proc finish() {
        \\  defer {
        \\    run false
        \\  }
        \\  exit 5
        \\}
        \\finish()
        ,
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "trace", "--raw", "--trace-format", "jsonl", "commands.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 3 }, result.term);
    try testing.expectEqual(2, std.mem.count(u8, result.stderr, "\"api_id\":\"module.process.run\""));
    try testing.expectEqual(2, std.mem.count(u8, result.stderr, "\"kind\":\"run.start\""));
    try testing.expectEqual(2, std.mem.count(u8, result.stderr, "\"kind\":\"run.end\""));
    try testing.expectEqual(2, std.mem.count(u8, result.stderr, "\"error\":{\"kind\":\"nonzero-exit\""));
    try testing.expectEqual(1, std.mem.count(u8, result.stderr, "\"kind\":\"runtime.error\""));

    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "commands.xsh",
        .data = "defer {\n  run false\n}\nexit 0\n",
    });
    const entry = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "trace", "--raw", "--trace-format", "jsonl", "commands.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 3 }, entry.term);
    try testing.expectEqual(1, std.mem.count(u8, entry.stderr, "\"error\":{\"kind\":\"nonzero-exit\""));
    try testing.expectEqual(0, std.mem.count(u8, entry.stderr, "\"kind\":\"runtime.error\""));
}

test "wait until polls, honors pacing timeout and propagates from a try block" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\var polls = 0
        \\wait until {
        \\  polls += 1
        \\  polls >= 3
        \\} within 1s every 1ms
        \\assert polls == 3
        \\let late: Result[Unit] = try {
        \\  wait until false within 20ms backoff 5ms..10ms
        \\}
        \\match late {
        \\  Ok(_) => assert false
        \\  Err(failure) => assert failure is Timeout
        \\}
        \\print "done"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n", ran.stdout);
}

test "wait until formats canonically and stays checkable" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "wait.xsh",
        .data =
        \\let step = 5ms
        \\wait   until  true  within   5s
        \\wait until true within 5s   every   step
        \\wait until true within 5s backoff 1ms  ..  step
        \\
        ,
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const formatted = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "fmt", "wait.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, formatted.term);
    const text = try tmp.dir.readFileAlloc(testing.io, "wait.xsh", arena, .limited(zxsh.max_source_bytes));
    try testing.expectEqualStrings(
        \\let step = 5ms
        \\wait until true within 5s
        \\wait until true within 5s every step
        \\wait until true within 5s backoff 1ms..step
        \\
    , text);
    const stable = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "fmt", "--check", "wait.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, stable.term);
    const checked = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "check", "wait.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, checked.term);
}

test "desugar expands sugar forms with comments, fresh hidden names, and stable output" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "source.xsh",
        .data =
        \\proc publish(dest_1: Path, verbose: Bool) -> Result[Int] {
        \\  # stop early
        \\  guard verbose else {
        \\    # no output
        \\    return -1
        \\  }
        \\  let label = "ok"
        \\  print "ok" unless verbose
        \\  atomically replace dest_1 as partial {
        \\    # body
        \\    print $partial
        \\  }
        \\  for i, row in [1] {
        \\    wait until true within 5s
        \\    print $i $row
        \\  }
        \\  let _ = delay_1
        \\  let _ = label
        \\  fail .Busy()
        \\}
        \\
        ,
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const desugared = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "desugar", "source.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, desugared.term);
    try testing.expect(std.mem.indexOf(u8, desugared.stdout, "  guard " ) == null);
    try testing.expect(std.mem.indexOf(u8, desugared.stdout, "  if verbose {} else {\n    # no output\n    return -1\n  }\n") != null);
    try testing.expect(std.mem.indexOf(u8, desugared.stdout, "  if verbose {} else {\n    print \"ok\"\n  }\n") != null);
    try testing.expect(std.mem.indexOf(u8, desugared.stdout, "    let dest_2: Path = dest_1\n") != null);
    try testing.expect(std.mem.indexOf(u8, desugared.stdout, "    let partial: Path = fs.temp_sibling(dest_2)?\n") != null);
    try testing.expect(std.mem.indexOf(u8, desugared.stdout, "    {\n      # body\n      print $partial\n    }\n") != null);
    try testing.expect(std.mem.indexOf(u8, desugared.stdout, "for {index: i, value: row} in [1] |> enumerate() {\n") != null);
    try testing.expect(std.mem.indexOf(u8, desugared.stdout, "let delay_2: Duration = 100ms") != null);
    try testing.expect(std.mem.indexOf(u8, desugared.stdout, "  return Err(.Busy())\n") != null);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "desugared.xsh", .data = desugared.stdout });
    const again = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "desugar", "desugared.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, again.term);
    try testing.expectEqualStrings(desugared.stdout, again.stdout);
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "clean.xsh",
        .data =
        \\pure checked_port(raw: Int) -> Result[Int] {
        \\  fail "bad" unless raw > 0
        \\  guard raw < 65536 else { fail "large" }
        \\  Ok(raw)
        \\}
        \\
        \\
        ,
    });
    const clean = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "desugar", "clean.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, clean.term);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "clean-out.xsh", .data = clean.stdout });
    const formatted = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "fmt", "--check", "clean-out.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, formatted.term);
}

test "an invalid set annotation does not make its empty initializer unannotated" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const result = try zxsh.prepare(state.allocator(), "sets.xsh",
        \\let invalid: Set[List[Str]] = set.empty()
        \\let missing = set.empty()
        \\let unknown: Unknown = set.empty()
    , .run);
    try testing.expect(result == .rejected);
    const diagnostics = result.rejected.diagnostics;
    try testing.expectEqual(@as(usize, 4), diagnostics.len);
    try testing.expectEqualStrings("check.set-element-type", diagnostics[0].code);
    try testing.expectEqualStrings("check.local-inference", diagnostics[1].code);
    try testing.expectEqualStrings("check.unknown-type", diagnostics[2].code);
    try testing.expectEqualStrings("check.local-inference", diagnostics[3].code);
}

test "live children omit entries that vanish before their metadata lookup" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(testing.io, "entries", .default_dir);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "entries/item", .data = "" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "children.xsh", .data =
        \\let children = fs.children(p"entries", ordered: false)?
        \\p"entries".rename(to: p"gone")
        \\for entry in children { print $entry.name }
        \\assert fs.children(p"entries") is Err(_)
        \\for entry in fs.children(p"gone")? { print $entry.name }
        \\
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "children.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try testing.expectEqualStrings("item\n", result.stdout);
}

test "raw trace follows the signal hook through shutdown and escalation" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    for ([_]bool{ false, true }) |repeat| {
        const send = "process.kill(process.current_pid()?, signal: \"USR1\")?\n";
        const source = try std.mem.concat(arena, u8, &.{ "on USR1 [process, error] {\n", if (repeat) send else "", "exit 0\n}\n", send });
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "hook.xsh", .data = source });
        const result = try std.process.run(arena, testing.io, .{
            .argv = &.{ tool, "trace", "--raw", "hook.xsh" },
            .cwd = .{ .dir = tmp.dir },
        });
        try testing.expectEqual(std.process.Child.Term{ .exited = if (repeat) 128 + @intFromEnum(std.posix.SIG.USR1) else 0 }, result.term);
        var events = std.mem.tokenizeScalar(u8, result.stderr, '\n');
        for ([_][]const u8{ "signal.received", "signal.hook.enter", "signal.escalate", "signal.hook.exit", "signal.forward" }) |kind| {
            if (!repeat and std.mem.eql(u8, kind, "signal.escalate")) continue;
            while (events.next()) |line| {
                if (std.mem.indexOf(u8, line, "kind=signal.") == null) continue;
                try testing.expect(std.mem.indexOf(u8, line, kind) != null);
                try testing.expect(std.mem.indexOf(u8, line, "signal=b\"USR1\"") != null);
                break;
            } else return error.TestUnexpectedResult;
        }
    }
}

test "hook registration after signal capture reports the hook declaration" {
    var state = std.heap.ArenaAllocator.init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "hook.xsh", .data = "unix.signal_setup([\"HUP\"])?\non SIGHUP [] {}\n" });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const result = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "hook.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 3 }, result.term);
    try testing.expectEqualStrings("", result.stdout);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "err: signal-hook: entry-script signal hooks conflict with signal capture") != null);
    try testing.expect(std.mem.indexOf(u8, result.stderr, "hook.xsh:2:1-2:16") != null);
}

test "a failed signal hook interrupting a command exits through error cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "hook.xsh", .data =
        \\error HookFailed = failed(message: Str)
        \\on USR1 [error] {
        \\  Err(HookFailed.failed(message: "boom"))?
        \\}
        \\errdefer { eprint "cleanup" }
        \\run sh -c r"kill -USR1 $PPID; sleep 2"
        \\print "continued"
        \\
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsh, arena);
    const ran = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "hook.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 3 }, ran.term);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expectEqualStrings("cleanup\n", ran.stderr);
}

test "check accepts platform signal hook names and rejects exported hooks" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "hooks.xsh",
        .data =
        \\on HUP [] {}
        \\on SIGUSR1 [] {}
        \\on ALRM [] {}
        \\on XCPU [] {}
        \\on XFSZ [] {}
        \\
        ,
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const accepted = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "check", "hooks.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, accepted.term);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "exported.xsh", .data = "export on SIGINT [] {}\n" });
    const rejected = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "check", "exported.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 2 }, rejected.term);
    try testing.expect(std.mem.indexOf(u8, rejected.stderr, "check.signal-hook") != null);
}

test "immediate retry propagation reports the failing command and procedure call" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const fetch =
        \\proc fetch() [process, error] -> Result[Str] {
        \\  run.text /bin/sh -c "exit 22"
        \\}
        \\
    ;
    for ([_][]const u8{ "[0ms]", "[1s] on (is Timeout)", "backoff 100ms..5s within 30s on (is Timeout)" }) |schedule| {
        const text = try std.mem.concat(arena, u8, &.{ fetch, "let value = retry ", schedule, " {\n  fetch()?\n}?\n" });
        const ran = try runCounted(arena, text, &.{});
        try testing.expectEqual(@as(u8, 3), ran.status);
        try testing.expectEqual(@as(u64, 0), ran.stats.live_bytes);
        try testing.expect(std.mem.startsWith(u8, ran.stderr, "err: `/bin/sh` exited 22\ncwd: "));
        try testing.expect(std.mem.endsWith(u8, ran.stderr, "\nargv: /bin/sh -c 'exit 22'\nexecutable: zxsh\nat t.xsh:2:3-2:32\ncall path:\n  1. proc fetch at t.xsh:5:3-5:10\n"));
    }
}

test "nested retries retain the command trace through error cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const source =
        \\proc fetch() [process, error] -> Result[Str] {
        \\  errdefer { print "cleanup" }
        \\  run.text /bin/sh -c "exit 22"
        \\}
        \\proc outer() -> Result[Str] {
        \\  retry [] { fetch()? }?
        \\}
        \\let result = retry [] { outer()? }?
    ;
    const ran = try runCounted(state.allocator(), source, &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("cleanup\n", ran.stdout);
    try testing.expect(std.mem.endsWith(u8, ran.stderr,
        "at t.xsh:3:3-3:32\ncall path:\n  1. proc outer at t.xsh:8:25-8:32\n  2. proc fetch at t.xsh:6:14-6:21\n"));
    const program = try zxsh.prepare(state.allocator(), "t.xsh", source, .run);
    try testing.expect(program == .program);
    try testing.checkAllAllocationFailures(testing.allocator, runUnderAllocator, .{ program, 3 });
}

test "retry backoff doubles delays, stops at its limit and selects by facet" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\var attempts = 0
        \\let value = retry backoff 1ms..2ms within 30s {
        \\  attempts += 1
        \\  assert attempts >= 3
        \\  attempts
        \\}
        \\assert value == Ok(3)
        \\var limited_attempts = 0
        \\let limited: Result[Int] = retry backoff 10ms..10ms within 45ms {
        \\  limited_attempts += 1
        \\  Err(error.failure("x"))?
        \\}
        \\assert limited is Err(_)
        \\assert limited_attempts >= 2 and limited_attempts <= 5
        \\var selected_attempts = 0
        \\let selected: Result[Int] = retry backoff 1ms..2ms within 30s on (is Timeout) {
        \\  selected_attempts += 1
        \\  Err(error.failure("not a timeout"))?
        \\}
        \\assert selected is Err(_)
        \\assert selected_attempts == 1
        \\print "done"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n", ran.stdout);
}

test "retry backoff formats canonically and traces its attempt bound" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "retry.xsh",
        .data =
        \\let cap = 5ms
        \\let value = retry   backoff  1ms .. cap   within 5s   on (is Timeout){
        \\  1
        \\}
        \\
        ,
    });
    const tool = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, @import("test_paths").zxsht, arena);
    const formatted = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "fmt", "retry.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, formatted.term);
    const text = try tmp.dir.readFileAlloc(testing.io, "retry.xsh", arena, .limited(zxsh.max_source_bytes));
    try testing.expectEqualStrings(
        \\let cap = 5ms
        \\let value = retry backoff 1ms..cap within 5s on (is Timeout) {
        \\  1
        \\}
        \\
    , text);
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "traced.xsh",
        .data =
        \\let value = retry backoff 10ms..20ms within 100ms {
        \\  1
        \\}
        \\
        ,
    });
    const traced = try std.process.run(arena, testing.io, .{
        .argv = &.{ tool, "trace", "--raw", "--trace-format", "jsonl", "traced.xsh" },
        .cwd = .{ .dir = tmp.dir },
    });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, traced.term);
    try testing.expect(std.mem.indexOf(u8, traced.stderr, "\"kind\":\"retry.attempt\"") != null);
    try testing.expect(std.mem.indexOf(u8, traced.stderr, "\"max_attempts\":6") != null);
}

test "retry backoff reports its schedule diagnostics" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    try expectFirstCode(arena, "let r = retry backoff 1s..5s { 1 }\n", "parse.expected-keyword");
    try expectFirstCode(arena, "let r = retry backoff 1s within 5s { 1 }\n", "parse.expected-token");
    try expectFirstCode(arena, "let r = retry { 1 }\n", "parse.expected-token");
    try expectFirstCode(arena, "let first = 1\nlet r = retry backoff first..5s within 5s { 1 }\n", "check.type-mismatch");
    try expectFirstCode(arena, "proc again() [error] -> Result[Int] {\n  retry backoff 1s..5s within 5s { 1 }\n}\n", "check.effect-violation");
}

test "retry selects declared facets through an erased error" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error FetchError = Busy(message: Str) : Transient | Fatal(message: Str)
        \\var attempts = 0
        \\proc attempt(fatal: Bool) [error] -> Result[Str] {
        \\  attempts += 1
        \\  if fatal { return Err(FetchError.Fatal(message: "stop")) }
        \\  if attempts < 3 { return Err(FetchError.Busy(message: "again")) }
        \\  "ok"
        \\}
        \\let text = retry [0ms, 0ms] on (is Transient) { attempt(false)? }?
        \\assert text == "ok"
        \\assert attempts == 3
        \\let stopped = retry [0ms] on (Transient) { attempt(true)? }
        \\assert attempts == 4
        \\assert stopped is Err(_)
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try expectFirstCode(state.allocator(), "let value = retry [] on (is Bogus) { 1 }\n", "check.pattern-constructor");
}

test "retry selectors match variants, alternations and facets" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\error FetchError = Busy(message: Str) : NotFound | Fatal(message: Str)
        \\var attempts = 0
        \\proc fail(error_value: FetchError) -> Result[Str, FetchError] {
        \\  attempts += 1
        \\  Err(error_value)
        \\}
        \\let stopped = retry [0ms, 0ms] on (FetchError.Busy) { fail(FetchError.Fatal(message: "original"))? }
        \\match stopped { Err(FetchError.Fatal {message}) => assert message == "original"; else => assert false }
        \\assert attempts == 1
        \\attempts = 0
        \\let exhausted = retry [0ms, 0ms] on (FetchError.Busy | FetchError.Fatal) { fail(FetchError.Busy(message: "again"))? }
        \\assert attempts == 3
        \\match exhausted { Err(FetchError.Busy {message}) => assert message == "again"; else => assert false }
        \\attempts = 0
        \\let faceted = retry [0ms] on (NotFound) { fail(FetchError.Busy(message: "facet"))? }
        \\assert attempts == 2
        \\attempts = 0
        \\let nested = retry [0ms] on (FetchError.Busy) {
        \\  retry [] on (FetchError.Busy) { fail(FetchError.Busy(message: "inner"))? }?
        \\}
        \\assert attempts == 2
        \\match nested { Err(FetchError.Busy {message}) => assert message == "inner"; else => assert false }
        \\print "done"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n", ran.stdout);
    try expectFirstCode(arena, "error FetchError = Busy(message: Str)\nproc attempt() -> Result[Str, FetchError] { Err(FetchError.Busy(message: \"busy\")) }\nlet result = retry [] on (FetchError.Busy {message}) { attempt()? }\n", "check.pattern-test-binding");
    try expectFirstCode(arena, "error FetchError = Busy(message: Str)\nproc attempt() -> Result[Str, FetchError] { Err(FetchError.Busy(message: \"busy\")) }\nlet result = retry [] on (FetchError.Busy as failure) { attempt()? }\n", "check.pattern-test-binding");
    try expectFirstCode(arena, "proc attempt() -> Result[Str, Str] { Err(\"busy\") }\nlet result = retry [] on (\"busy\") { attempt()? }\n", "check.retry-pattern");
    try expectFirstCode(arena, "error FetchError = Busy(message: Str)\nerror OtherError = Busy(message: Str)\nproc attempt() -> Result[Str, FetchError] { Err(FetchError.Busy(message: \"busy\")) }\nlet result = retry [] on (OtherError.Busy) { attempt()? }\n", "check.pattern-type");
    try expectFirstCode(arena, "error FetchError = Busy(message: Str)\nproc attempt() -> Result[Str, FetchError] { Err(FetchError.Busy(message: \"busy\")) }\nlet result = retry [] on (NotFound) { attempt()? }\n", "check.pattern-type");
}

test "retry attempt defer failures become attempt errors without masking the primary" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\error FetchError = Busy(message: Str) : NotFound | Fatal(message: Str)
        \\var attempts = 0
        \\var cleaned = 0
        \\proc cleanup() -> Result[Unit, FetchError] {
        \\  cleaned += 1
        \\  Err(FetchError.Fatal(message: "secondary"))
        \\}
        \\proc attempt() -> Result[Str, FetchError] {
        \\  attempts += 1
        \\  Err(FetchError.Busy(message: "primary"))
        \\}
        \\let result = retry [0ms] on (NotFound) {
        \\  defer cleanup()?
        \\  attempt()?
        \\}
        \\match result { Err(FetchError.Busy {message}) => assert message == "primary"; else => assert false }
        \\assert attempts == 2 and cleaned == 2
        \\let cleaned_only = retry [0ms] on (FetchError.Busy) {
        \\  defer cleanup()?
        \\  "success"
        \\}
        \\match cleaned_only { Err(FetchError.Fatal {message}) => assert message == "secondary"; else => assert false }
        \\print "done"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "secondary") != null);
    try testing.expectEqualStrings("done\n", ran.stdout);
}

test "exit inside a retry attempt aborts instead of retrying" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\let result = retry [0ms] on (_) {
        \\  print "attempt"
        \\  exit 7
        \\}
        \\print "after"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 7), ran.status);
    try testing.expectEqualStrings("attempt\n", ran.stdout);
}

test "delay-free retry reads a narrowed binding before overwriting it" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\var cur: Int? = 1
        \\if cur != null {
        \\  let saved = retry [] {
        \\    let old = cur
        \\    cur = null
        \\    old
        \\  }?
        \\  assert saved == 1
        \\  assert cur == null
        \\}
        \\print "done"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n", ran.stdout);
}

test "retry loop transfers keep the enclosing loop target and run cleanup" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\var iterations = 0
        \\var cleaned = 0
        \\for number in [1, 2, 3] {
        \\  iterations += 1
        \\  let ignored = retry [] {
        \\    defer { cleaned += 1 }
        \\    if number == 1 { continue }
        \\    if number == 2 { break }
        \\    "unused"
        \\  }
        \\}
        \\assert iterations == 2
        \\assert cleaned == 2
        \\print "done"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n", ran.stdout);
}

test "retry selection accepts a nominal variant over a broad error result" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error FetchError = Busy(message: Str) | Fatal(message: Str)
        \\proc escaped() -> Result[Str, FetchError] {
        \\  let result = retry [0ms] on (FetchError.Busy) {
        \\    return Err(FetchError.Fatal(message: "escape"))
        \\  }
        \\  "wrong"
        \\}
        \\match escaped() {
        \\  Err(FetchError.Fatal {message}) => assert message == "escape"
        \\  else => assert false
        \\}
        \\print "done"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n", ran.stdout);
}

test "a try block in a stream producer keeps yielding across suspension" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\stream items() [] -> Stream[Int] {
        \\  let attempt = try {
        \\    yield 1
        \\    2
        \\  }
        \\  yield attempt ?? 0
        \\}
        \\stream rows() -> Stream[Int] {
        \\  let value: Result[Unit] = try {
        \\    yield 3
        \\    yield 4
        \\  }
        \\  value?
        \\}
        \\for item in items() { print $item }
        \\for item in rows() { print $item }
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("1\n2\n3\n4\n", ran.stdout);
}

test "ProcessError variants can be constructed and selected as a family" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const arena = state.allocator();
    const ran = try runCounted(arena,
        \\let result: Result[Unit, ProcessError] = retry [] on (ProcessError) { Err(ProcessError.NotFound(message: "missing", status: null))? }
        \\match result { Err(ProcessError.NotFound {message}) => assert message == "missing"; else => assert false }
        \\print "done"
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n", ran.stdout);
}

test "a typed Result proc returns a successful body's deferred cleanup failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error E = Bad(message: Str)
        \\proc cleanup() -> Result[Unit, E] { Err(E.Bad(message: "cleanup")) }
        \\proc work() -> Result[Int, E] { defer cleanup()?; 1 }
        \\let result = work()
        \\match result {
        \\  Ok(value) => { print $value }
        \\  Err(E.Bad {message}) => { print "bad:" $message }
        \\}
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("bad: cleanup\n", ran.stdout);
}

test "a runtime fault in a typed Result proc's defer stays fatal" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error Primary = Bad(message: Str)
        \\proc operation() [error] -> Result[Int, Primary] {
        \\  defer { let quotient = 1 / 0 }
        \\  return Ok(7)
        \\}
        \\let _ = operation()
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "division by zero") != null);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "match-no-arm") == null);
}

test "top-level typed defers propagate cleanup failures" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error E = Bad(message: Str)
        \\proc cleanup() -> Result[Unit, E] { Err(E.Bad(message: "cleanup-fail")) }
        \\defer cleanup()?
        \\print "body"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("body\n", ran.stdout);
    try testing.expect(std.mem.startsWith(u8, ran.stderr, "err[runtime.error]: cleanup-fail\n"));
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "err: E.Bad: cleanup-fail\n") != null);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "at t.xsh:3:1-4:1\n") != null);
    var primary_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer primary_state.deinit();
    const primary = try runCounted(primary_state.allocator(),
        \\error E = Bad(message: Str)
        \\proc cleanup() -> Result[Unit, E] { Err(E.Bad(message: "cleanup-fail")) }
        \\proc bad() -> Result[Unit, E] { Err(E.Bad(message: "primary")) }
        \\defer cleanup()?
        \\let x = bad()?
        \\print "body"
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), primary.status);
    try testing.expectEqualStrings("", primary.stdout);
    try testing.expect(std.mem.startsWith(u8, primary.stderr, "cleanup error [E.Bad] at t.xsh:4:1: cleanup-fail\n"));
    try testing.expect(std.mem.indexOf(u8, primary.stderr, "err: E.Bad: primary\n") != null);
    try testing.expect(std.mem.indexOf(u8, primary.stderr, "at t.xsh:5:9-5:15\n") != null);
}

test "retry attempt cleanup errors report the enclosing call span" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error E = Busy(message: Str) | Fatal(message: Str)
        \\var attempts = 0
        \\var cleaned = 0
        \\proc attempt() -> Result[Str, E] {
        \\  attempts += 1
        \\  if attempts < 3 { Err(E.Busy(message: "busy")) } else { "done" }
        \\}
        \\proc cleanup() -> Result[Unit, E] {
        \\  cleaned += 1
        \\  if attempts == 1 { Err(E.Fatal(message: "first-cleanup")) } else { Ok() }
        \\}
        \\proc work() [time] -> Result[Str, E] {
        \\  retry [0ms, 0ms] on (E.Busy) {
        \\    defer cleanup()?
        \\    attempt()?
        \\  }
        \\}
        \\let result = work()
        \\assert attempts == 3 and cleaned == 3
        \\match result { Ok(value) => print $value; else => assert false }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 0), ran.status);
    try testing.expectEqualStrings("done\n", ran.stdout);
    try testing.expectEqualStrings("cleanup error [E.Fatal] at t.xsh:18:14: first-cleanup\n", ran.stderr);
}

test "retry body cleanup failure preserves the deferred propagation span" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error E = Fatal(message: Str)
        \\proc cleanup() -> Result[Unit, E] { Err(E.Fatal(message: "cleanup")) }
        \\proc work() [time] -> Result[Str, E] {
        \\  retry [] on (E.Fatal) {
        \\    defer cleanup()?
        \\    "ok"
        \\  }
        \\}
        \\let value = work()?
        \\print $value
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expect(std.mem.startsWith(u8, ran.stderr, "err: E.Fatal: cleanup\n"));
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "at t.xsh:5:11-5:20\n") != null);
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "  1. proc work at t.xsh:9:13-9:19\n") != null);
}

test "an implicit main returning a typed Result reports its failure" {
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\error E = Bad(message: Str)
        \\proc main() -> Result[Str, E] { Err(E.Bad(message: "boom")) }
        \\
    , &.{});
    try testing.expectEqual(@as(u8, 3), ran.status);
    try testing.expectEqualStrings("", ran.stdout);
    try testing.expect(std.mem.startsWith(u8, ran.stderr, "err: E.Bad: boom\n"));
    try testing.expect(std.mem.indexOf(u8, ran.stderr, "at t.xsh:1:1-1:1\n") != null);
}

test "Linux path write to a full device preserves errno" {
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    std.Io.Dir.cwd().access(testing.io, "/dev/full", .{}) catch return error.SkipZigTest;
    var state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer state.deinit();
    const ran = try runCounted(state.allocator(),
        \\if let Err(failure) = p"/dev/full".write(b"x") {
        \\  assert (failure.errno ?? -1) == 28
        \\  assert failure.message.ends_with(": No space left on device (os error 28)")
        \\} else { assert false }
        \\
    , &.{});
    try testing.expectEqualStrings("", ran.stderr);
    try testing.expectEqual(@as(u8, 0), ran.status);
}
