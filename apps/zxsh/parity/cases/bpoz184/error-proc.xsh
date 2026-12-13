error MetricError = Invalid(detail: Str) | Missing
proc invalid(detail: Str) [error] { Err(MetricError.Invalid(detail:)) }
proc missing() [error] { Err(MetricError.Missing()) }
pure nested() -> Result[Result[Int]] { Ok(Err(MetricError.Invalid(detail: "nested"))) }
if let Err(e) = invalid("bad") { print $e.message }
if let Err(e) = missing() { print $e.message }
if let Ok(inner) = nested() {
  if let Err(e) = inner { print $e.message }
}
