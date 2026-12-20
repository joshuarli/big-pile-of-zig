type Box[T] = {value: T?}
const a = 3
const b: Box[Int] = Box(value: a)
print ${b.value ?? 0}
