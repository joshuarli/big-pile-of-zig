pure identity(value: Int) -> Int { value }
pure other(value: Int) -> Int { value }
let first: Pure = identity
let second: Pure = identity
let third: Pure = other
assert first == second
assert first != third
