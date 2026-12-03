proc f() -> Any { }
proc g() -> Result[Any] { }
let _: Any = f()
let _ = g()?
