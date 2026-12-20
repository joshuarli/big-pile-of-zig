cli main(ok = false) [error, io] {
  let result = try {
    fail "oops" when ! ok
    3
  }
  if let Err(e) = result {
    print "caught"
    exit 1
  }
  print "finished"
  Ok()
}
