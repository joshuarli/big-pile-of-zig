type Box[T] = {value: T, extra: Int = 9, items: List[T] = []}
type Envelope[T] = {item: Box[T]}
pure boxed(value) { Box(value:) }
pure wrapped(value) { Envelope(item: boxed(value)) }
let number = wrapped(7)
let word = wrapped("kept")
assert number.item.value == 7
assert word.item.value == "kept"
assert number.item.extra == 9
assert word.item.items.len() == 0
