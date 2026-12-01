type Box[T] = {value: T, items: List[T] = []}
type Count = Box[Int]
const made = Count(value: 7)
const explicit = Count(value: 4, items: [5])
print ${made.value + made.items.len()}
print ${explicit.value + explicit.items[0]}
