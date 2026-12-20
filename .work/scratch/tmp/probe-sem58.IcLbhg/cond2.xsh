pure p() -> Result[Bool] { Ok(true) }
pure b() -> Result[Bool] { if true and p() { return Ok(true) }
 Ok(false) }
print (b()?)
