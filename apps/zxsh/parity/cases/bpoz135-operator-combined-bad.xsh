pure mixed(value) -> UInt {
  let _ = value == 4
  let _ = value + 1
  value / 2
}
pure forward(value) -> UInt { mixed(value) }
print forward(false)
