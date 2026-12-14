proc f(n: Int) {
  return when n == 0
  f(n - 1)
  return Ok(n)
}
f(1)
