pure good() -> Result[Str, Str] { "ab" }
proc f() -> Result[Int] {
  var n = 0
  for c in good() { n = n + 1 }
  return Ok(n)
}
print ${f()?}
