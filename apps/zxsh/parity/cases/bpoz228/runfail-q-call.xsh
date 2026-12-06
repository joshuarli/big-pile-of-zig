proc f() -> Result[Unit] {
  run false
  Ok()
}
proc g() -> Result[Unit] {
  f()?
  print "not reached"
  Ok()
}
match g() { Ok(_) => print "ok"; Err(e) => print "err ${e.message}" }
