proc failed() [error] -> Unit {
  assert 1 == 2, "callee mismatch"
}
let captured: Result[Unit] = try { failed() }
print ${captured is Err(AssertionError.Failed)}
match captured {
  Ok(_) => print "unexpected"
  Err(failure) => print $failure.message
}
proc observed() [error] -> Result[Unit] {
  assert false, "observed callee"
}
let direct = observed()
print ${direct is Err(AssertionError.Failed)}
match direct {
  Ok(_) => print "unexpected"
  Err(failure) => print $failure.message
}
