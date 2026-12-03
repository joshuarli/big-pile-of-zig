pure divide(value, spare, divisor: Int) -> UInt { let _ = spare; value / divisor }
let unsigned: UInt = 9
print divide(unsigned, "a", 2)
print divide(divisor: 3, spare: false, value: 12)
