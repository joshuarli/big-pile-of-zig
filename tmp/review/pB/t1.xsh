enum Item { Empty, Pair(Int, Str) }
pure f(v: Item) -> Int { match v { Pair(n, _) => n, Empty => 0 } }
print ${f(.Pair(3, "x"))} ${f(.Empty)}
