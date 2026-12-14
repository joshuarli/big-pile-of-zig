proc f() -> Result[Unit] {
  with root = fs.open_root(p".")? {
    defer { print "d2" }
    run false
  }
  Ok()
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
