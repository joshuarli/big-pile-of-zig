pure accepts(value: Str?) -> Int { let _ = value; 0 }
pure forward(value) { accepts(value) }
let _ = forward(17)
