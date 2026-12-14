proc f() -> Result[Unit] {
  with root = fs.open_root(p".")? {
    run false
  }
  Ok()
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
