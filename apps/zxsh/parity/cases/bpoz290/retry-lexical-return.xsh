proc outer() -> Result[Int] {
  let value = retry [] {
    return Ok(7)
  }?
  value
}
print ${outer()?}
