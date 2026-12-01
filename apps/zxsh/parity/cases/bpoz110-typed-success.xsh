error Trouble = Bad(code: Int)
proc one() [error] -> Result[Int, Trouble] { return Ok(8) }
proc forward() [error] -> Result[Int, Trouble] { return one()? }
match forward() {
  Ok(value) => print f"ok={value}"
  Err(Trouble.Bad {code}) => print f"bad={code}"
}
