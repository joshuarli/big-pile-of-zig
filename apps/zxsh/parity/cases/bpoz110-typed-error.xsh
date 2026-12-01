error Trouble = Bad(code: Int)
proc fail_one() [error] -> Result[Int, Trouble] { return Err(Trouble.Bad(7)) }
proc forward() [error] -> Result[Int, Trouble] { return fail_one()? }
match forward() {
  Ok(value) => print f"ok={value}"
  Err(Trouble.Bad {code}) => print f"bad={code}"
}
