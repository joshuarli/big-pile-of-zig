type Box[T] = {value: T}
type W[T] = {v: Box}
type X = W[Int]
