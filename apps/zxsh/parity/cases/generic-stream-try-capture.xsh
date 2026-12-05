error OtherFailure = Changed(message: Str)
stream failing(other: Result[Int, OtherFailure]) [error] -> Stream[Int] { yield 1; yield other? }
pure select(items, flag: Bool) { let _ = flag; items }
pure relay(items) { let arguments = {flag: true, items: items}; select(...arguments) }
proc captured(other: Result[Int, OtherFailure]) [error] -> Result[Int] {
  try { let copied = [item for item in relay(failing(other))]; copied.len() }
}
match captured(Ok(5)) { Ok(n) => print $n; Err(e) => print "err" }
match captured(Err(OtherFailure.Changed(message: "x"))) { Ok(n) => print $n; Err(e) => print "err" }
