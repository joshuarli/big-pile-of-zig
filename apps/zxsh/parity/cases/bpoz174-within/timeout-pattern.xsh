for limit in [0ms, 5s] {
  let result = within limit { 7 }
  match result {
    Ok(n) => print $n
    Err(is Timeout) => print "timeout"
    Err(failure) => print $failure.message
  }
}
