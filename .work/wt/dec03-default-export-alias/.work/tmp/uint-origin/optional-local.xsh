const bad = -2
let bad_runtime = -2
pure negative() -> Int { -1 }
pure take(n: UInt? = { let n = -1; n }) -> UInt? { n }
let value = take()
assert value == null
