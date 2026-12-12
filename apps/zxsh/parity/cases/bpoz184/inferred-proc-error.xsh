error MetricError = Invalid(source_path: Str, line: Int) | Contract
proc invalid(source_path: Str, line: Int) [error] {
  Err(MetricError.Invalid(source_path:, line:))
}
proc contract() [error] {
  return Err(MetricError.Contract())
}
match invalid("src/main", 7) {
  Err(MetricError.Invalid {source_path, line}) => print f"{source_path}:{line}"
  else => print "unexpected"
}
match contract() {
  Err(MetricError.Contract) => print "contract"
  else => print "unexpected"
}

proc checked(line: Int) [error] {
  if line < 0 { Err(MetricError.Invalid(source_path: "src/main", line:)) } else { line }
}
print (checked(4)?)
print (checked(-1) is Err(MetricError.Invalid))

proc reverse_checked(line: Int) [error] {
  if line >= 0 { line } else { Err(MetricError.Invalid(source_path: "src/main", line:)) }
}
print (reverse_checked(5)?)
print (reverse_checked(-2) is Err(MetricError.Invalid))
