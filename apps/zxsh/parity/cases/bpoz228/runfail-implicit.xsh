proc f() {
  run false
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
