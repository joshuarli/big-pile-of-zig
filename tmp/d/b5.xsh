proc f(d: Int) {
  return when d == 0
  f(d - 1)
  return Ok(3) when d == 1
}
f(1)
