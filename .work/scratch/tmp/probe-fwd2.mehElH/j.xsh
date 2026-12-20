type Box[T] = {value: T}
type Plain = {value: Int}
const v = b.value
const a = Box(value: b.value)
const b = Box(value: 1)
