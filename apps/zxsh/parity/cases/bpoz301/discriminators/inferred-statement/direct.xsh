use steps
let result = steps.show(steps.Missing)
match result {
  Ok(_) => print "unexpected"
  Err(e) => print f"error {e.message}"
}
let next = steps.show(steps.Found("x"))
match next {
  Ok(_) => print "ok"
  Err(e) => print f"error {e.message}"
}
