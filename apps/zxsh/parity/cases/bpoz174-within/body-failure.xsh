proc failed() [time, error] -> Result[Int] {
  let result = within 5s { error.fail("body failed")
    1
  }
  result ?? 9
}
match failed() {
  Ok(_) => print "swallowed"
  Err(failure) => print $failure.message
}
