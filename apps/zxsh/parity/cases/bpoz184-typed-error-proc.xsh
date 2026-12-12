error MetricError = Invalid(message: Str) : InvalidData | Missing
proc invalid(message: Str) [error] { Err(MetricError.Invalid(message:)) }
error OtherError = Bad(message: Str)
proc other() [error] { Err(OtherError.Bad(message: "other")) }
proc nested() [error] -> Result[Result[Int]] { Ok(Err(MetricError.Invalid(message: "nested"))) }
if let Err(e) = invalid("bad") { assert e.message == "bad" } else { assert false }
if let Err(e) = other() { assert e.message == "other" } else { assert false }
if let Ok(inner) = nested() { if let Err(e) = inner { assert e.message == "nested" } else { assert false } } else { assert false }
