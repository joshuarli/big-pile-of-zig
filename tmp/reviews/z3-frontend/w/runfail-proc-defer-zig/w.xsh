proc f() -> Result[Unit] {
  defer { print "d" }
  run false
  Ok()
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
