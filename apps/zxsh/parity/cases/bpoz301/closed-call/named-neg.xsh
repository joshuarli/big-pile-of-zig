pure half(v: UInt) -> Int { v / 2 }
let part: pure(v: UInt) -> Int = half
let x: Int = -1
print part(v: x)
