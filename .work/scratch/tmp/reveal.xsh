nominal type Box[T] = {value: T}
let count: Box[Int] = Box(value: 7)
reveal_type(count)
