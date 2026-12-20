type Box[T] = {value: T}
type Plain = {value: Int}
const outer = Plain(value: inner.value)
const inner = Box(value: 1)
print ${outer.value}
