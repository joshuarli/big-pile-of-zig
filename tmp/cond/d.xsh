error Stop = Bad(message: Str)
proc ready(x: Int) [error] -> Result[Bool] {
  return Err(Stop.Bad(message: "not ready")) when x == 2
  Ok(x == 1)
}
proc w(x: Int) [error] -> Result[Int] {
  var n = 0
  while ready(x) {
    n += 1
    return Ok(n)
  }
  Ok(n)
}
print ${w(1)?} ${w(3)?}
print ${w(2)?}
