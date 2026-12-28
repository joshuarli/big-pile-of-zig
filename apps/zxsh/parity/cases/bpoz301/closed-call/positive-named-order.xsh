pure sum(a: UInt,b: UInt) -> UInt { a*10+b }
let f: pure(a: UInt,b: UInt)->UInt = sum
proc note(label: Str, n: Int) [io] -> Int { print $label; n }
print f(b: note("b", 2), a: note("a", 1))
