error E = Missing(code: Int)
pure g() -> Result[Int, E] { Err(.Missing(code: 1)) }
let x = g()?
print "unreached"
