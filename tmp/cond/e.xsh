error Stop = Bad(message: Str)
proc ready(x: Int) [error] -> Result[Bool] {
  return Err(Stop.Bad(message: "not ready")) when x == 2
  Ok(x == 1)
}
proc t(x: Int) [error] -> Result[Int, Stop] {
  if ready(x) { return Ok(1) }
  Ok(0)
}
print "x"
