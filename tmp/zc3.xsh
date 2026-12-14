error E = A(message: Str, n: Int) | B(message: Str)
pure f(k: Int) -> Result[Int, E] { if k == 0 { Err(E.A(message: "raw a", n: 3)) } else { Err(E.B(message: "raw b")) } }
match f(0) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
match f(1) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
match f(0) {
  Ok(_) => print "ok"
  Err(E.A {message, n}) => print $message
  Err(_) => print "other"
}
