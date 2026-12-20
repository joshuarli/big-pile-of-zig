pure p() -> Result[Bool] { Ok(true) }
pure b() -> Result[Bool] {
  let flag = ! p()
  Ok(flag)
}
