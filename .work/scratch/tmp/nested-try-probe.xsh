let inner: Result[Int, Str] = Err("data")
pure wrapped(value: Result[Int, Str]) -> Result[Result[Int, Str]] { Ok(value) }
match try { wrapped(inner)? } {
  Ok(value) => assert value == inner
  Err(_) => assert false
}
