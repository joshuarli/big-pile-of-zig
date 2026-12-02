type Parts = {high: UInt, low: UInt}
pure parts(value) -> Parts { {high: value / 2, low: value % 2} }
pure ratio(left, right) -> UInt { left / right }
let result = parts(9)
print (result.high) (result.low) (ratio(8s, 2s))
