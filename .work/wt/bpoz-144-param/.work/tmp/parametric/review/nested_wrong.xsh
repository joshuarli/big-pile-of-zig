type Box[T] = {value: T}
type Wrap[T] = {item: Box[T]}
type I = Wrap[Int]
let x = I(item: {value: "bad"})
