pure half(v: UInt) -> Int { v / 2 }
let part: pure(v: UInt) -> Int = half
print part("2")
