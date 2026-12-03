pure negative() -> Int { -1 }
pure target(value: UInt? = { let n = negative(); n }) -> UInt? { value }
let handle: Pure = target
let result = handle.call()
assert result == null
