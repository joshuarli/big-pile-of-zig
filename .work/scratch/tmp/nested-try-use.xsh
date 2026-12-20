let inner: Result[Int, Str] = Err("data")
pure wrapped(value: Result[Int, Str]) -> Result[Result[Int, Str]] { Ok(value) }
let x = try { wrapped(inner)? }
print $x
