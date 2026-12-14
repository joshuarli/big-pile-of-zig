error E = Bad
pure good() -> Result[Map[Int], E] { {first: 4} }
pure f() -> Result[Int, E] {
  var n = 0
  for {key, value} in good() { n += value }
  return Ok(n)
}
print "ok"
