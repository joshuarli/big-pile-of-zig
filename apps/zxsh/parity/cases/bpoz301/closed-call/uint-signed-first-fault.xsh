pure sum(a: UInt,b: UInt) -> UInt { a+b }
let f: pure(a: UInt,b: UInt)->UInt = sum
proc note(label: Str, n: Int) [io] -> Int { print $label; n }
print f(a: note("a", -1), b: note("b", -2))
