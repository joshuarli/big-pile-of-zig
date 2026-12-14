error E = Missing(code: Int)
pure good() -> Result[Str, E] { "ab" }
pure f() -> Result[Int, E] {
  var n = 0
  for c in good() { n = n + 1 }
  Ok(n)
}
assert f() == Ok(2)
print "ok"
