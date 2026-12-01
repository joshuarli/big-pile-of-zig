pure found() -> Result[Str] { Ok("ready") }
proc missing() [error] -> Result[Str] {
  error.fail("missing")?
  return Ok("unreachable")
}

if let Ok(value) = found() {
  print $value
} else {
  print "not found"
}

if let Ok(value) = missing() {
  print "unexpected"
} else {
  print "not found"
}
