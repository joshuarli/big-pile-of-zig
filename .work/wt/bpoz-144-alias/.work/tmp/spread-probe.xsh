type Box[T] = {value: T, items: List[T] = []}
type Count = Box[Int]
let input = {value: 5}
let a = Count(...input)
print $a.value
