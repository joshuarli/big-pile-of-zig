proc report(value: Str) [io] -> Str {
  print $value
  return value
}
proc apply(callback, value) [io] {
  callback(value)
}
let result = apply(report, "ground helper")?
assert result == "ground helper"
print $result
