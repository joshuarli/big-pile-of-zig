proc value() -> Result[Int, Str] { return Ok(5) }
proc relay(callback) { callback(); 1 }
relay(value)?
