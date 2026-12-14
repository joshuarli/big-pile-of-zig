pure ready() -> Result[Bool] { Ok(true) }
pure f() -> Int { if ready() { 1 } else { 2 } }
print ${f()}
