type Box[T] = {value: T, extra: Int = 9, items: List[T] = []}
type Envelope[T] = {item: Box[T]}
pure boxed(value) { Box(value:) }
pure wrapped(value) { Envelope(item: boxed(value)) }
let n = wrapped(7)
let s = wrapped("text")
print ${n.item.value + n.item.extra} $s.item.value ${s.item.items.len()}
