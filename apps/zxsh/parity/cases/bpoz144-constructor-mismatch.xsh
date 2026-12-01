type Box[T] = {value: T}
type Count = Box[Int]
let value = Count(value: "wrong")
