type Box[T] = {value: T?}
let x: Box[Int] = Box(value: null)
print ${x.value == null}
