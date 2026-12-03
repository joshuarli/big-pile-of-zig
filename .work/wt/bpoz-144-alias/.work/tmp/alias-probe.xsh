type Box[T] = {value: T, items: List[T] = []}
type Count = Box[Int]
const literal: Box[Int] = {value: 3, items: [4]}
const made = Count(value: 7)
const spread = Count(...{value: 9})
print ${literal.value + literal.items[0]}
print ${made.value + made.items.len()}
print $spread.value
