pure good() -> Result[Map[Int], Str] { {first: 4} }
proc f() -> Result[Int] {
  var n = 0
  for {key, value} in good() { n = n + value }
  return Ok(n)
}
print ${f()?}
