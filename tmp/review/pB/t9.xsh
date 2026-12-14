enum Item { Empty, Pair(a: Int, b: Str) }
let a: Item = .Pair(b: "x", a: 1)
print ${a == Pair(1, "x")}
