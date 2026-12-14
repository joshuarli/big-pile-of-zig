error E = Missing(code: Int)
pure g() -> Result[Int, E] { Err(.Missing(code: 1)) }
proc h() [io, error] { defer { print "d" }; let x = g()?; print "no" }
h()
