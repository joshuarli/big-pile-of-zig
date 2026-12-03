type Box[T] = {value: T}
type Wrap[T] = {box: Box[T], value: T}
let x = Wrap(box: Box(value: []), value: [1])
print ${x.value.len()}
