pure half(v: UInt) -> Int { v / 2 }
let f: pure(v: UInt) -> Int = half
let x: UInt = 6
print f(x)
