error MetricError = Invalid(path: Str, line: Int, detail: Str) | Missing
proc invalid(source_path: Str, line: Int, detail: Str) [error] {
  Err(MetricError.Invalid(path: source_path, line:, detail:))
}
invalid("file", 7, "bad")?
