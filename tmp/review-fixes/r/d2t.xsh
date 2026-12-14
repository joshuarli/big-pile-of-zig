error E = Bad
pure good() -> Result[Map[Int], E] { {first: 4} }
pure total() -> Result[Int, E] {
  var n = 0
  for {key, value} in good() { n += value }
  return Ok(n)
}
assert total() == Ok(4)
print "ok"
