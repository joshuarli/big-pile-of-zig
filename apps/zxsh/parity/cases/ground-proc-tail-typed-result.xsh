error Fault = Missing(code: Int)
proc source() -> Result[Int, Fault] { Err(Fault.Missing(7)) }
proc relay() { source() }
let value: Result[Int, Fault] = relay()
assert value is Err(Fault.Missing)
