proc ready() [error] -> Result[Unit] { return Ok() }
match ready() {
  Ok(value) => print "done"
  Err(_) => print "fail"
}
