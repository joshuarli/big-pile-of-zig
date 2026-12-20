pure ready() -> Result[Bool] { Ok(true) }
pure check() { if ready() { return true }
  false }
print (check())
