let saved = with root = fs.tempdir()? {
  root.write(p"note", "kept")
  let location = root.host_path()?
  defer { print ${root.exists(p"note") ?? false} }
  location
}?
print ${saved.exists()?}
let closed = with root = fs.open_root(p".")? {
  root.close()
  7
}
print ${closed?}
