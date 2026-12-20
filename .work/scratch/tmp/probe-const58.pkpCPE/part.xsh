type Box[T] = {value: T}
const a = Box(value: 3)
const b = Box(value: a.value)
print ${b.value}
