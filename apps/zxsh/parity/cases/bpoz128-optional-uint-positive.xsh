pure accepts(value: UInt?) -> Int { let _ = value; 7 }
let positive: Int = 7
assert accepts(positive) == 7
assert accepts(null) == 7
