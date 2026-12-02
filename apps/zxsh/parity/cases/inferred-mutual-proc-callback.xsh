proc report(value: Str) [io] -> Str { print $value; value }
proc left(callback, remaining) -> Str {
  if remaining == 0 { callback("left") } else { right(callback, remaining - 1) }
}
proc right(callback, remaining) -> Str {
  if remaining == 0 { callback("right") } else { left(callback, remaining - 1) }
}
proc run_value() [io] -> Str { left(report, 3) }
print run_value()
