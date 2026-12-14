use shapes as s
pure f() -> Result[Int, s.Lookup] { Err(.Denied("no")) }
let r = f()
print ${r is Err(s.Lookup.Denied)}
