proc g() -> Result[Int] { Ok(1) }
with x = 1 { print "a" }
with y = g() { print "b" }
with z = fs.open_root(p".") { print "c" }
