pure invoke_value(n: UInt) -> UInt { n }
let f: pure(n: Int) -> UInt = invoke_value
print f(-1)
