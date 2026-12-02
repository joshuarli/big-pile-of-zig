pure divide(value, divisor: Int) -> UInt { value / divisor }
pure forward(value) -> UInt { divide(value, 2) }
print forward(false)
