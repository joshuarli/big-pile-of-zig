error Trouble = Bad(message: Str)
proc value() [error] -> Result[Int, Trouble] { Ok(1) }
proc relay() [error] -> Result[Int, Trouble] { return Ok(value()?) }
let _ = relay()?
