type Box[T] = {value: T, items: List[T] = []}
const a: Box[Int] = {value: 3}
print ${a.items.len()}
