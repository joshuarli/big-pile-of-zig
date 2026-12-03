const bad = -2
let bad_runtime = -2
pure negative() -> Int { -1 }
pure take(n: UInt = if true { -1 } else { 0 }) -> Int { n * 2 }
print ${take()}
