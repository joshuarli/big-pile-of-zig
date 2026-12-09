proc f() -> Result[Unit, Str] { Err("fail") }
proc g(b: Bool) -> Result[Unit] { if b { f() } else { f() } }
g(true)
