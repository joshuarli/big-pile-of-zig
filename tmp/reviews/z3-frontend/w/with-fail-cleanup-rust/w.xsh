proc f() -> Result[Unit] {
  with root = fs.open_root(p".")? {
    defer { print "cleanup" }
    fail "inner"
  }
  Ok()
}
match f() { Ok(_) => print "ok"; Err(e) => print $e.message }
