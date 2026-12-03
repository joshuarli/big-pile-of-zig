type Box[T] = {value: T}
type Count = Box[Int]
let x = Count(value: "wrong")
