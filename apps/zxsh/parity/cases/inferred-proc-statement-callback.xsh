proc report(value: Str) [io, error] -> Result[Unit] {
  if value == "fail" { fail "halt" }
  print $value
}
proc twice(callback, value) [io, error] { callback(value); callback(value); 2 }
proc signal() [io] -> Result[Unit] { print "signal" }
proc after(callback) [io, error] { callback(); 9 }
assert twice(report, "hello")? == 2
assert after(signal)? == 9
let failed = twice(report, "fail")
match failed {
  Err(_) => print "halted"
  Ok(_) => print "unexpected"
}
