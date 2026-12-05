error CountError = Invalid(count: UInt)
proc count() [io] -> UInt {
  print "count"
  return 7
}
match Err(CountError.Invalid(count())) {
  Err(CountError.Invalid {count}) => assert count == 7
  Err(error) => assert false, error.message
  Ok(_) => assert false, "expected an error"
}
