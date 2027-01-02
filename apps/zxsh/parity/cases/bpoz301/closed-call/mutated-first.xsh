pure sum(a: UInt, b: UInt) -> UInt { a+b }
let f: pure(a: UInt,b: UInt) -> UInt = sum
var x: Int = 2
proc change() [] -> Int { x = 7; 3 }
print f(x, change())
print $x
