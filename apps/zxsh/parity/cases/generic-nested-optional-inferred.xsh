type Box[T] = {value: T?}
pure get(b) { b.value }
let a: Box[Int?] = {value: 3}
let r = get(a)
print ${r ?? 1}
let q: Int? = r
