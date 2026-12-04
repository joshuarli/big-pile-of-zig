type Marker[T] = {name: Str}
type Pair[T] = {a: Marker[T], b: Marker[T]}
let pair = Pair(a: Marker(name: "x"), b: Marker(name: "y"))
