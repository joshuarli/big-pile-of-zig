type Box[T] = {value: T?}
let a: Box[Int?] = {value: 3}
let n: Int = (a.value ?? 4) ?? 5
print $n
