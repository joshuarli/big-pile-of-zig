let result = within 30ms { time.sleep(1s)
  1
}
match result {
  Ok(_) => print "late"
  Err(failure) => print f"{failure is Timeout}: {failure.message}"
}
