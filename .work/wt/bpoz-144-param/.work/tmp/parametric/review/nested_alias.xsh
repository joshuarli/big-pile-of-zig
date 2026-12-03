type Box[T] = {value: T}
type A[T] = Box[List[T]]
type B = A[Int]
