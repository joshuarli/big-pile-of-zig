const bounds = {low: -2}
pure choose(value: UInt? = bounds.low + 1) -> UInt? { value }
let value = choose()
assert value == null
