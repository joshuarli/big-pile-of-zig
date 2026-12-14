error E = Bad(code: Int)
proc a() -> Result[Int, E] { fail E.Bad(code: 1) }
proc b() -> Result[Int] { let v = a()?; Ok(v) }
match b() { Ok(v) => print "ok"; Err(e) => print $e.message }
