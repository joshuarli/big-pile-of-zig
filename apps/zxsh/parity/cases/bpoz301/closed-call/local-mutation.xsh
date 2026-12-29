pure sum(a: UInt,b: UInt) -> UInt { a+b }
let f: pure(a: UInt,b: UInt)->UInt = sum
proc calculate() -> Int { var x: Int = 2; f(x, { x = 7; 3 }) }
print calculate()
