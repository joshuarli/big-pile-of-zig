type Box[T] = {value: T}
type Plain = {value: Int}
const n = 3
const lit = Box(value: 3)
const typed: Box[Int] = Box(value: n)
const plain = Plain(value: n)
const rec = {value: n}
