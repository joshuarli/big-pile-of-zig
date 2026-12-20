type Box[T] = {value: T}
const outer = Box(value: alias)
const alias = inner
const inner = Box(value: 1)
print ${outer.value.value}
