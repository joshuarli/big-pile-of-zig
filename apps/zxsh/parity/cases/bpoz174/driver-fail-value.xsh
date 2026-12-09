let failed = test.fail(message: "cause")
match failed {
  Err(failure) => print (failure.message)
  Ok(_) => print "unexpected"
}
let caught: Result[Unit] = try { test.fail()? }
match caught {
  Err(failure) => print (failure.message)
  Ok(_) => print "unexpected"
}
