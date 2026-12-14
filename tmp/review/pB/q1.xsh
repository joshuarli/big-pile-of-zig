error E = Missing(code: Int)
error F = Other(code: Int)
pure g() -> Result[Int, F] { Err(.Other(code: 1)) }
pure f() -> Result[Int, E] { let x = g()?; Ok(x) }
print "x"
