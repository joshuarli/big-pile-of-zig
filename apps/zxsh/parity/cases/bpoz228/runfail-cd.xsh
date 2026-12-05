proc f() -> Result[Unit] {
  cd (p"/") {
    run false
  }
  Ok()
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
