pure good() -> Result[Map[Int], Str] { {first: 4} }
pure f() -> Result[Int, Str] {
  var n = 0
  for {key, value} in good() { n = n + value }
  Ok(n)
}
print ${f()?}
