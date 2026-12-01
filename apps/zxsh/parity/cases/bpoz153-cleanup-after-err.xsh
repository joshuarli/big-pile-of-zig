error Primary = Bad(message: Str)
proc operation() [error] -> Result[Int, Primary] {
  defer { let quotient = 1 / 0 }
  return Err(Primary.Bad(message: "primary"))
}
match operation() {
  Ok(value) => print f"ok={value}"
  Err(Primary.Bad {message}) => print f"bad={message}"
}
