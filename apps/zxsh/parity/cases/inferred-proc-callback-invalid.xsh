proc report(value: Str) [io] -> Str {
  print $value
  return value
}
proc deny(callback, value) [] {
  callback(value)
}
let result = deny(report, "forbidden")?
