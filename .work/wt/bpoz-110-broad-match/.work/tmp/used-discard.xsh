proc ready() [error] -> Result[Unit] { return Ok() }
match ready() {
  Ok(value) => print $value
  Err(_) => print "fail"
}
