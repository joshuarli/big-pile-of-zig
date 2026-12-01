error Issue = Broken(message: Str)
proc work() [error] -> Result[Int, Issue] { return Err(Issue.Broken("stop")) }
match work() {
  Ok(_) => print "wrong"
  Err(_) => print "failed"
}
