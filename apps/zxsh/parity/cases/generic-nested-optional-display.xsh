type Box[T] = {value: T?}
let a: Box[Int?] = {value: null}
print ${a.value ?? 4}
