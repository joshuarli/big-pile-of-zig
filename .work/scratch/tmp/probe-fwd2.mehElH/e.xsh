type Box[T] = {value: T}
type Plain = {value: Int}
const a: Box[Int] = Box(value: b.value)
const b = Box(value: 1)
