let inner: Result[Int, Str] = Err("data")
pure wrapped(value: Result[Int, Str]) -> Result[Result[Int, Str]] { Ok(value) }
let x: Result[Result[Int, Str]] = try { wrapped(inner)? }
