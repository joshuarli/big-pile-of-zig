error MetricError = Invalid(path: Str, line: Int, detail: Str) | Rise(name: Str, before: Int, after: Int) | Contract(detail: Str)
proc invalid(source_path: Str, line: Int, detail: Str) [error] { Err(MetricError.Invalid(path: source_path, line:, detail:)) }
match invalid("file", 7, "bad") {
  Ok(_) => print "ok"
  Err(_) => print "error"
}
