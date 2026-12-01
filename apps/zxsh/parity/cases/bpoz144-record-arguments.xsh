type Pair[A, B] = {first: A, second: B}
type Box[T] = {value: T}
type P = Pair[Str, Box[List[Int]]]
let value = P(first: "ok", second: {value: [3, 4]})
print $value.first ${value.second.value[1]}
