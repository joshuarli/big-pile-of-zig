use shapes as s
pure f() -> Result[Int, s.Lookup] { Err(.Denied("no")) }
let v = f()?
print "x"
