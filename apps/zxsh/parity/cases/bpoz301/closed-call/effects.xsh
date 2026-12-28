pure invoke_value(a: UInt, b: UInt) -> UInt { a + b }
let f: pure(a: UInt, b: UInt) -> UInt = invoke_value
proc note(label: Str, n: Int) [io] -> Int { print $label; n }
print f(b: note("b", 2), a: note("a", -1))
