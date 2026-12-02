pure accepts(value: UInt?) -> Int { let _ = value; 0 }
pure forward(value) { accepts(value) }
let count: Int = -1
let _ = forward(count)
