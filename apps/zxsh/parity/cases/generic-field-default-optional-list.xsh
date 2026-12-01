type Box[T] = {value: T, maybe: List[T]? = []}
type Count = Box[Int]
let item = Count(value: 7)
print ${(item.maybe ?? []).len()}
