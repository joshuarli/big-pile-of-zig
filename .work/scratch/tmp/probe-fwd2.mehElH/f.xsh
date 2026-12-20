type Box[T] = {value: T}
type Plain = {value: Int}
const a = Box(value: b)
const b = Box(value: 1)
const c = Box(value: b)
