const bad = -2
let bad_runtime = -2
pure negative() -> Int { -1 }
pure take(n: UInt? = { -1 }) -> UInt? { n }
let value = take()
assert value == null
