type Box[T] = {value: T, items: List[T] = []}
type Number = Box[Int]
type Text = Box[Str]
let first = Number(value: 3)
let second = Text(value: "text")
let third = Number(value: 5)
print $first.value ${first.items.len()}
print $second.value ${second.items.len()}
print $third.value ${third.items.len()}
