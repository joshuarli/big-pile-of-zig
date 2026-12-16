##! Generic record constructor alias fixture.
type Box[T] = {value: T}
type Count = Box[Int]
let count = Count(value: 7)
print ${count.value + 1}
