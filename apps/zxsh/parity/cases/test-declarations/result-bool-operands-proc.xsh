proc check(r: Result[Bool, Str]) -> Result[Int, Str] {
  var n = 0
  while !r and n < 3 { n += 1 }
  if (r or false) and n == 0 { return 10 }
  n
}
match check(Ok(false)) {
  Ok(v) => print "ok $v"
  Err(e) => print "err $e"
}
match check(Ok(true)) {
  Ok(v) => print "ok $v"
  Err(e) => print "err $e"
}
match check(Err("bad")) {
  Ok(v) => print "ok $v"
  Err(e) => print "err $e"
}
