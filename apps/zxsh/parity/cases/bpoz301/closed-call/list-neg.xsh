pure half(v: UInt) -> Int { v / 2 }
let p: List[pure(v: UInt) -> Int] = [half]
let x: Int = -1
print p[0](x)
