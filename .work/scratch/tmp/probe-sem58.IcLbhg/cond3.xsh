pure p() -> Result[Bool] { Ok(true) }
pure b() -> Bool { if true and p() { return true }
 false }
print (b())
