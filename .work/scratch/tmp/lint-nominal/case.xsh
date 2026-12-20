nominal type Box[T] = {value: T}
nominal type Count = Box[Int]
let count = Count(value: 7)
print ${count.value + 1}
