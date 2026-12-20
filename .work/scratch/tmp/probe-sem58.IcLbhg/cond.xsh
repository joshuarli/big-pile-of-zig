pure p() -> Result[Bool] { Ok(true) }
proc check() -> Result[Bool] { if p() { return Ok(true) }
 Ok(false) }
print (check()?)
