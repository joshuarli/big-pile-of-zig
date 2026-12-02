proc left(action, value, count) {
  if count == 0 { return value }
  right(action, value, count - 1)
}
proc right(action, value, count) [] {
  if count == 0 { return action(value) }
  left(action, value, count - 1)
}
proc report(value: Str) [io] -> Str { print $value; return value }
let result = left(report, "peer", 1)?
