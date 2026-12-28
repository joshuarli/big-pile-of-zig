pure invoke_value(a: UInt, b: UInt) -> UInt { a + b }
let f: pure(a: UInt,b: UInt) -> UInt = invoke_value
let row = {a:3,b:4}
print f(...row)
