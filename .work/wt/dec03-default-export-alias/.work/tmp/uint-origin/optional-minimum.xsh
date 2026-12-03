const bad = -2
let bad_runtime = -2
pure negative() -> Int { -1 }
pure take(n: UInt? = -9223372036854775808) -> UInt? { n }
let value = take()
assert value == null
