p"src".mkdir()
p"src/a".write("a")
proc attempt(label: Str, outcome: Result[Unit]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(e) => print f"{label}: {e.message}"
  }
}
attempt("empty", archive.create(p"x.tar", p"src", [], .Tar))
attempt("zip", archive.create(p"x.zip", p"src", [p"a"], .Zip))
attempt("absolute", archive.create(p"x.tar", p"src", [p"/etc"], .Tar))
attempt("parent", archive.create(p"x.tar", p"src", [p"a/../a"], .Tar))
attempt("noroot", archive.create(p"x.tar", p"nosuch", [p"a"], .Tar))
attempt("noentry", archive.create(p"x.tar", p"src", [p"a", p"missing"], .Tar))
attempt("first", archive.create(p"x.tar", p"src", [p"a"], .Tar))
attempt("collide", archive.create(p"x.tar", p"src", [p"a"], .Tar))
attempt("noleaf", archive.create(p"src/..", p"src", [p"a"], .Tar))
attempt("level", archive.create(p"y.tar", p"src", [p"a"], .Cpio, level: 3))
attempt("rootfile", archive.create(p"y.tar", p"src/a", [p"a"], .Tar))
attempt("noparent", archive.create(p"nodir/y.tar", p"src", [p"a"], .Tar))
p"src/dir".mkdir()
p"src/dir/f".write("f")
p"src/via".symlink(to: p"dir")
attempt("through-link", archive.create(p"z.tar", p"src", [p"via/f"], .Tar))
attempt("through-link-cpio", archive.create(p"z.cpio", p"src", [p"via/f"], .Cpio))
attempt("link-itself", archive.create(p"z.tar", p"src", [p"via"], .Tar))
attempt("replace-dir", archive.create(p"src/dir", p"src", [p"dir/f"], .Tar, collision: .Replace))
