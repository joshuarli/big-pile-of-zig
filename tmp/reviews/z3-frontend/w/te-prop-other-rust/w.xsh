error E = Bad(code: Int)
error F = Worse
proc a() -> Result[Int, E] { fail E.Bad(code: 1) }
proc b() -> Result[Int, F] { let v = a()?; Ok(v) }
