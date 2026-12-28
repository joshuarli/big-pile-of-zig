pure invoke_value(v: UInt?) -> Int { v ?? 1 }
let f: pure(v: UInt?) -> Int = invoke_value
let x: Int = 6
print f(x)
print f(null)
