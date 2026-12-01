const numbers = [3, 4, 5]
type Box[T] = {value: T, items: List[T] = []}
const row: Box[Int] = {items: numbers, value: 8}
let copy = row
copy.items += [6]
print ${row.items.len()} ${copy.items.len()} ${row.items[1]}
