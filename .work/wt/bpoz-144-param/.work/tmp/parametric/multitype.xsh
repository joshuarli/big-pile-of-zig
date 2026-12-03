type Pair[A, B] = {first: A, second: B}
type P = Pair[Str, Int]
let x = P(first: "ok", second: 2)
print $x.first $x.second
