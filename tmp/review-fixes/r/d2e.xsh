error E = Bad()
pure good() -> Result[Map[Int], E] { {first: 4} }
pure bad() -> Result[Map[Int], E] { Err(.Bad()) }
pure total2() -> Result[Int, E] {
  var n = 0
  for {key, value} in bad() { n += value }
  return Ok(n)
}
assert total2() is Err(_)
print "ok"
