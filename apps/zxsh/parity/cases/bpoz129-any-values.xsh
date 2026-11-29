let values: List[Any] = [42, "text", null, true]
assert values[0].require(Int)? == 42
assert values[1].require(Str)? == "text"
assert values[2] is Null
assert values[3].require(Bool)?
pure unit() -> Unit {}
let value: Any = unit()
assert value is Unit
