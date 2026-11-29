pure select(flag, left, right) {
  let result = if flag { left } else { right }
  result
}
assert select(true, 42, 7) == 42
assert select(false, "left", "right") == "right"
