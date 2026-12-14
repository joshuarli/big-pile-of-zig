proc f(x: Int) -> Result[Int] {
  guard x > 0 else { return Ok(0) }
  Ok(x)
}
print ${f(-1)?} ${f(3)?}
