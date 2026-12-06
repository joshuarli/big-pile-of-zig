# Origin: Path.mkdir's `parents` and Path.with_ext in Rust XSH 2c92eebef
# (crates/xsh-registry/src/signature/methods.rs: FsMkdir as fs::create_dir or
# fs::create_dir_all, PathWithExt as Path::with_extension), which
# showcase/archive-unpack.xsh stages and names its outputs with.
proc show(label: Str, outcome: Result[Unit]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
proc make(target: Path, parents: Bool) [fs, error] -> Result[Unit] {
  target.mkdir(parents: parents)?
}
proc make_default(target: Path) [fs, error] -> Result[Unit] {
  target.mkdir()?
}
show("new", make(p"a", false))
show("again", make(p"a", false))
show("nested", make(p"x/y", false))
show("nested true", make(p"x/y", true))
show("again default", make_default(p"a"))
p"f".write("x")
show("file", make(p"f", false))
show("file default", make_default(p"f"))
show("under file", make(p"f/z", false))
print p"a".with_ext("")
print p"a.tar.gz".with_ext("")
print p"a.tar.gz".with_ext("zip")
print p"dir.d/a".with_ext("x")
print p".hidden".with_ext("x")
print p"/".with_ext("x")
print p"a.".with_ext("y")
print p"a/".with_ext("y")
print p"..".with_ext("y")
print p"a.b".with_ext(".c")
