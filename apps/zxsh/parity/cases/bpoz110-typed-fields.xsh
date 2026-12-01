error Trouble = Bad(code: Int, message: Str)
proc one() [error] -> Result[Int, Trouble] { return Err(Trouble.Bad(7, "details")) }
proc forward() [error] -> Result[Int, Trouble] { return one()? }
match forward() {
  Ok(value) => print f"ok={value}"
  Err(Trouble.Bad {message, code}) => print f"bad={code}:{message}"
}
