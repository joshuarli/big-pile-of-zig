type Box[T] = {value: T}
type Number = Int
type Counts = Box[Number]
let value = Counts(value: 1)
let wrong: Box[Str] = value
