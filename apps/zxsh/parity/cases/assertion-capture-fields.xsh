let condition = false
let captured = try { assert condition, "checked field" }
match captured {
  Ok(_) => print "unexpected"
  Err(AssertionError.Failed {message}) => print $message
}
let comparison = try { test.eq(1, 2)? }
match comparison {
  Ok(_) => print "unexpected"
  Err(AssertionError.Failed {message}) => print $message
}
pure returned() -> Result[Unit, AssertionError] { return try { assert false, "returned" } }
match returned() {
  Ok(_) => print "unexpected"
  Err(AssertionError.Failed {message}) => print $message
}
