proc f() -> Result[Unit] {
  env ({A: "1"}) {
    run false
  }
  Ok()
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
