proc observed(value: Bool) [io] -> Bool {
  print $value
  return value
}
assert (observed(false) and observed(true)) or (observed(true) and observed(true)), "unexpected"
