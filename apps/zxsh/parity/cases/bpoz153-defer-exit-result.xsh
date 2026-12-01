error Primary = Bad(message: Str)
proc operation() [error, process] -> Result[Int, Primary] {
  defer { print "outer" }
  defer { exit 7 }
  defer { let quotient = 1 / 0 }
  return Err(Primary.Bad("primary"))
}
match operation() {
  Ok(value) => print f"ok={value}"
  Err(Primary.Bad {message}) => print f"bad={message}"
}
