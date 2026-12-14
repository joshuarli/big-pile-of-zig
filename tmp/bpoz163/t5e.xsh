proc f(n: Int) {
  f(n - 1)
  return Ok(n)
}
f(1)
