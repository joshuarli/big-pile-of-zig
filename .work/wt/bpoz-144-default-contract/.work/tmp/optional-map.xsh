type Box[T] = {value: T, maybe: Map[T]? = {}}
type Count = Box[Int]
let x = Count(value: 7)
print ${(x.maybe ?? {}).len()}
