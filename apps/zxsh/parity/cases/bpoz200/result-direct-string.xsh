proc f() -> Result[Unit, Str] { Err("fail") }
proc h() -> Result[Unit] { return f() }
