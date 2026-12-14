type Box[T] = {value: T}
const n = 3
const a = Box(value: n)
assert a.value == 3
