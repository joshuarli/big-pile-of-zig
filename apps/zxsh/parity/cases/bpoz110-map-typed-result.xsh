error Primary = Bad(message: Str)
let m: Map[Int] = {["x"]: 1}
proc number(m: Map[Int]) [error] -> Result[Int, Primary] { return m.get("missing")? }
match number(m) {
  Ok(value) => print f"ok={value}"
  Err(Primary.Bad {message}) => print f"bad={message}"
}
