error E = Missing(code: Int)
pure g() -> Result[Int] { Err("plain") }
pure f() -> Result[Int, E] { let x = g()?; Ok(x) }
print "x"
