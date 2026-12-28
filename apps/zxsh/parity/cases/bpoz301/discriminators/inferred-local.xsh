enum Step { Missing, Found(Str) }
proc show(step: Step) {
  match step {
    Missing => { fail "m" }
    Found(token) => print $token
  }
}
proc report(outcome: Result[Any, Error]) {
  match outcome {
    Ok(_) => print "ok"
    Err(e) => print f"error {e.message}"
  }
}
report(show(Missing))
report(show(Found("x")))
