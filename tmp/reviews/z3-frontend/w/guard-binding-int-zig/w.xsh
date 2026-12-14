proc f(x: Int) -> Result[Int] {
  guard let y = x else { return Ok(0) }
  Ok(y)
}
print ${f(1)?}
