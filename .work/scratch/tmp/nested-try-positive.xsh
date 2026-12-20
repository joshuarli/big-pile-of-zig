let inner: Result[Int, Str] = Ok(3)
pure wrapped(value: Result[Int, Str]) -> Result[Result[Int, Str]] { Ok(value) }
match try { wrapped(inner)? } {
  Ok(value) => {
    assert value == inner
    print "ok"
  }
  Err(_) => assert false
}
