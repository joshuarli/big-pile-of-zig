proc mark_relpath(label: Str, value: RelPath) [io] -> RelPath {
  print $label
  return value
}
let root = fs.tempdir()?
root.write(p"data", "payload")?
root.symlink(
  path: mark_relpath("module-path", p"link"),
  target: mark_relpath("module-target", p"data"),
)?
assert root.readlink(p"link")? == p"data"
