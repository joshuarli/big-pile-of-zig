let inner: Result[Int, Str] = Err("data")
pure wrapped(value: Result[Int, Str]) -> Result[Result[Int, Str]] { Ok(value) }
match try { wrapped(inner)? } {
  Ok(value) => print "ok"
  Err(_) => print "err"
}
