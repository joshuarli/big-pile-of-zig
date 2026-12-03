type Box[T] = {value: T}
type C = Box[Int]
let x = C(value: "bad")
