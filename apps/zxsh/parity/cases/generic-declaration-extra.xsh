type Box[T] = {value: T}
type Bad = Box[Int, Str]
