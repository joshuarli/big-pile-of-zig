type Box[T] = {value: T?}
let x = Box(value: 5)
print ${x.value ?? 0}
