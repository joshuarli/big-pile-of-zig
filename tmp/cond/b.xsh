error Stop = Bad(message: Str)
proc ready(x: Int) [error] -> Result[Bool] {
  return Err(Stop.Bad(message: "not ready")) when x == 2
  Ok(x == 1)
}
if ready(1) { print "top" }
while ready(3) { print "never" }
print "done"
