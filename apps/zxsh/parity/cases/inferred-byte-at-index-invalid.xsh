pure at(value, index) { value.byte_at(index) ?? -1 }
let one: UInt = 1
let _ = at("é", one)
