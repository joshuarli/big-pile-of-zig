proc read(found: Bool) [io, error] -> Result[Int] {
  print "reading"
  if found { return Ok(9) }
  return error.fail("missing")
}
match read(false) {
  Err(_) => print "rejected"
  Ok(value) => print $value
}
match read(true) {
  Ok(value) => print $value
  Err(_) => print "wrong"
}
