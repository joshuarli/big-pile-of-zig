type Box[T] = {value: T}
type Wrong = Box[Int, Str]
