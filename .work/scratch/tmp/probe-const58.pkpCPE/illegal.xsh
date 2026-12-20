type Box[T] = {value: T}
let n = 9
const b = Box(value: n)
print ${b.value}
