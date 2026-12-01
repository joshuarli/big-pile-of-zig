type Box[T] = {value: T}
type Wrap[T] = {box: Box[T]}
let x = Wrap(box: Box(value: 5))
print $x.box.value
