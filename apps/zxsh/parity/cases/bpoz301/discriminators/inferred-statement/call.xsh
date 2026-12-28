use steps
proc report(outcome: Result[Any, Error]) {
  match outcome {
    Ok(_) => print "ok"
    Err(e) => print f"error {e.message}"
  }
}
report(steps.show(steps.Missing))
report(steps.show(steps.Found("x")))
