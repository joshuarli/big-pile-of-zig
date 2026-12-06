proc write_root_marker(root: FsRoot, name: RelPath) [fs, error] {
  root.write(name, name.display())
}

test test_relpath_parameter_reaches_root_write {
  let root = fs.tempdir()?
  defer root.close()
  write_root_marker(root, "first")
  assert root.read_text(p"first")? == "first"
  assert root.exists(p"first")?
}
