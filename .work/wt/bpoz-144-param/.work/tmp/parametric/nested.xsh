type Box[T] = {value: T}
type B = Box[List[Int]]
let b = B(value: [3, 4])
print ${b.value[1]}
