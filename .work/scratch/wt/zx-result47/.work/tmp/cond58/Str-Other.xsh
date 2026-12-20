error Stop = Bad(message: Str)
error Other = Bad(message: Str)
pure p() -> Result[Bool, Str] { Err("unready") }
pure b() -> Result[Int, Other] {
  if p() { return Ok(1) }
  Ok(2)
}
print ${b() is Err(_)}
