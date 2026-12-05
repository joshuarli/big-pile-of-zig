proc f() [process, error] -> Result[Unit] {
  run false
  Ok()
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
