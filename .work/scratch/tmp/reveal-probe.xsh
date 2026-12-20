let inner: Result[Int, Str] = Err("data")
pure wrapped(value: Result[Int, Str]) -> Result[Result[Int, Str]] { Ok(value) }
reveal_type(wrapped(inner))
reveal_type(wrapped(inner)?)
