error Stop = Bad(message: Str)
proc ready(x: Int) [error] -> Result[Bool] {
  return Err(Stop.Bad(message: "not ready")) when x == 2
  Ok(x == 1)
}
proc c(x: Int) [error] -> Result[Int] {
  if ready(x) { return Ok(1) }
  Ok(0)
}
print ${c(1)?} ${c(3)?}
print ${c(2)?}
