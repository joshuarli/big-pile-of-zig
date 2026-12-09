let result = within 300ms {
  let value = run.capture --bytes sh -c "trap 'touch terminated; exit 0' TERM; while :; do sleep 2; done"
  print "unreachable"
  42
}
match result {
  Err(is Timeout) => print "timeout"
  Err(failure) => print $failure.message
  Ok(value) => print $value
}
