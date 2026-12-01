type Box[T] = {value: T}
type Count = Box[Int]
let item = Count(value: "bad")
print $item.value
