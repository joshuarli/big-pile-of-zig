proc f(n: Int) -> Result[Int] {
  if n == 0 { run false }
  if n == 1 { run.text --timeout=10ms sleep 1 }
  Ok(n)
}
for n in [0, 1, 2] {
  match f(n) {
    Ok(_) => print "ok"
    Err(is Timeout) => print "timeout"
    Err(failure) => print "other"
  }
}
