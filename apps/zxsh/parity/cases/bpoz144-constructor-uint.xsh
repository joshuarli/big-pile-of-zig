type Box[T] = {value: T}
type Count = Box[UInt]
let value = Count(value: 7)
print $value.value
