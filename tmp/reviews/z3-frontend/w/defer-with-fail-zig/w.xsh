proc f() -> Result[Unit] {
  defer { print "d1" }
  with root = fs.open_root(p".")? {
    defer { print "d2" }
    run false
  }
  Ok()
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
