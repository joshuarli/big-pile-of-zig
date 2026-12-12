error MetricError = Invalid(detail: Str) | Missing
proc nested() [error] -> Result[Result[Int]] { Ok(Err(MetricError.Invalid(detail: "bad"))) }
let inner = nested()?
match inner {
  Ok(_) => print "ok"
  Err(_) => print "inner error"
}
