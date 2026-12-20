type Box[T] = {value: T}
const outer = Box(value: inner.value)
const inner = Box(value: 1)
print ${outer.value}
