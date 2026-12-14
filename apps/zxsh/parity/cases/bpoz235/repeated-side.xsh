pure f() -> Result[Int] { Ok(1) }
match f() {
  Ok(_) => print "a"
  Ok(1) => print "b"
  Err(_) => print "c"
}
