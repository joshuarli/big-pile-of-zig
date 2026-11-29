pure accepts(value: UInt?) -> Int { let _ = value; 0 }
pure forward(value: Int) -> Int { accepts(value) }
let dynamic: Int = -1
let rejected = forward(dynamic)
