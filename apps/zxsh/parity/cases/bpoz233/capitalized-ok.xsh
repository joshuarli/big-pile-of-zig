let r: Result[Int, Str] = Ok(1)
match r {
  Ok(Foo) => print "a"
  Err(e) => print "b"
}
