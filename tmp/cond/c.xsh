error Stop = Bad(message: Str)
proc ready(x: Int) [error] -> Result[Bool] {
  return Err(Stop.Bad(message: "not ready")) when x == 2
  Ok(x == 1)
}
pure p(r: Result[Bool]) -> Int { if r { 1 } else { 0 } }
print "x"
