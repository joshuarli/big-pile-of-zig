type Box[T] = {value: T, items: List[T] = []}
const literal: Box[Int] = {value: 3, items: [4]}
print ${literal.value + literal.items[0]}
