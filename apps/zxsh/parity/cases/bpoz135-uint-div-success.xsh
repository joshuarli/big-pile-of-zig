pure divide(value, divisor: Int) -> UInt { value / divisor }
print divide(9, 2)
print divide(divisor: 3, value: 12)
pure with_extra(value, spare, divisor: Int) -> UInt { let _ = spare; value / divisor }
let unsigned: UInt = 9
print with_extra(unsigned, "a", 2)
print with_extra(divisor: 3, spare: false, value: 12)
pure forward(value) -> UInt { divide(value, 2) }
print forward(10)
