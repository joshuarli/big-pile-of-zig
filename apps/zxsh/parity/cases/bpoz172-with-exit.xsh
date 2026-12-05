with root = fs.tempdir()? {
  root.write(p"note", "discard")
  defer { print ${root.exists(p"note") ?? false} }
  exit 4
}
