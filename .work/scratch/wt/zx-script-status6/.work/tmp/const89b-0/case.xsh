type Box[T] = {value: T}
const outer = Box(value: inner)
const inner = Box(value: 1)
print ${outer.value.value}
