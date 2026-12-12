pure factor(suffix: Str) -> UInt {
  let value: UInt = if suffix == "K" { 1024 } else if suffix == "M" { 1048576 } else { 1 }
  value
}

assert factor("K") == 1024
assert factor("M") == 1048576
assert factor("") == 1
