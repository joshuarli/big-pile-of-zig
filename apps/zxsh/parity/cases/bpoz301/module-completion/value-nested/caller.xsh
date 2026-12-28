use steps
proc report(outcome: Result[Any, Error]) {
  match outcome {
    Ok(_) => print "ok"
    Err(e) => print f"error {e.message}"
  }
}
report(steps.show(steps.One))
report(steps.show(steps.Middle))
report(steps.show(steps.Last(3)))
