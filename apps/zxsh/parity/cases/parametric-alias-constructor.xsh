type Box[T] = {value: T, items: List[T] = []}
type Count = Box[Int]
let item = Count(value: 7)
let next = Count(value: 9, items: [1, 2])
print $item.value ${item.items.len()}
print $next.value ${next.items.len()}
