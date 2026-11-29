proc f(x: Int) [error] -> Result[Int] {
  assert x > 0
  Ok(x)
}
print ${f(0)?}
