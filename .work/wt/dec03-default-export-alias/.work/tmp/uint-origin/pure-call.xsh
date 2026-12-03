const bad = -2
let bad_runtime = -2
pure negative() -> Int { -1 }
pure take(n: UInt = negative()) -> Int { n * 2 }
print ${take()}
