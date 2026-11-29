type Box = {value: Int}
pure pack(value) { Box(value: value) }
let box = pack(42)
assert box.value == 42
