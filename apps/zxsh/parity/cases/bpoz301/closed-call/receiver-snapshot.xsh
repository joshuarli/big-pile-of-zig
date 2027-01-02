pure left(a: UInt,b: UInt) -> UInt { a*10+b }
pure right(a: UInt,b: UInt) -> UInt { a+b*10 }
var f: pure(a: UInt,b: UInt)->UInt = left
proc change() [] -> Int { f = right; 2 }
let one: Int = 1
print f(one, change())
print f(one, 2)
