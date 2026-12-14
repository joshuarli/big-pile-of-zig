let dest = p"target"
dest.write("old")?
proc publish(dest: Path) [fs, error] -> Result[Str] {
  atomically replace dest as partial {
    partial.write("new")?
    return "early"
  }
  "published"
}
assert publish(dest)? == "early"
assert dest.read_text()? == "old"
