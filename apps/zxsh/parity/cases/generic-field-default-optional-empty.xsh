type Box[T] = {value: T? = null}
type Count = Box[Int]
let n = Count()
print ${n.value ?? 7}
