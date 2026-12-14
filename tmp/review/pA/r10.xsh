error E = Missing(code: Int)
pure good() -> Result[Map[Int], E] { {first: 4} }
pure f() -> Result[Int, E] {
  var n = 0
  for {key, value} in good() { n = n + value }
  Ok(n)
}
assert f() == Ok(4)
print "ok"
