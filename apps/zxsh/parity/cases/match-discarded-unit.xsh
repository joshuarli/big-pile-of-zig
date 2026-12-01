proc finish(found: Bool) [error] -> Result[Unit] {
  if found { return Ok() }
  return error.fail("missing")
}
match finish(true) {
  Err(_) => print "wrong"
  Ok(_) => print "finished"
}
match finish(true) {
  Ok(value) => print "bound"
  Err(_) => print "wrong"
}
proc choose(found: Bool) [error] -> Int {
  match finish(found) {
    Ok(value) => return 1
    Err(_) => return 2
  }
}
print ${choose(true)}
print ${choose(false)}
