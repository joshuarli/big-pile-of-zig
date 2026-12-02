proc report(value: Str) [io] -> Result[Str] { print $value; Ok(value) }
proc descend(callback, remaining) {
  if remaining == 0 { callback("complete") } else { ascend(callback, remaining - 1) }
}
proc ascend(callback, remaining) {
  if remaining == 0 { callback("complete") } else { descend(callback, remaining - 1) }
}
proc denied(callback) [] { let _ = descend(callback, 3) }
let _ = denied(report)
