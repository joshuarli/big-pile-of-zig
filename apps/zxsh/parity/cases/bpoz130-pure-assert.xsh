pure f(x: Int) -> Result[Int] {
  assert x > 0
  Ok(x)
}
print ${f(0)?}
