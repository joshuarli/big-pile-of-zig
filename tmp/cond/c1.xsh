error Stop = Bad(message: Str)
proc ready(x: Int) [error] -> Result[Bool] {
  return Err(Stop.Bad(message: "unready")) when x == 2
  Ok(x == 1)
}
proc check(x: Int) [error] -> Result[Str] {
  if ready(x) { return Ok("yes") }
  Ok("no")
}
print (check(1)?)
print (check(0)?)
if let Err(e) = check(2) { print "failed" }
