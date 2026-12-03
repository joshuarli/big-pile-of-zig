type Box[T] = {value: T}
type Wrap[T] = {box: Box[T]}
let x = Wrap(box: {value: 1})
