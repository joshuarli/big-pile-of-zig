type Box[T] = {value: T}
type Envelope[T] = {item: Box[T], label: Str}
type Counts = Envelope[Int]
let base = Counts(item: {value: 3}, label: "same")
let changed = {...base, item.value: 7}
print ${changed.item.value + base.item.value}
print $changed.label
