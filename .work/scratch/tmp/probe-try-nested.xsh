proc operation() -> Result[Int] { Ok(7) }
let outer = try { operation() }?
let nested = outer?
print $nested
