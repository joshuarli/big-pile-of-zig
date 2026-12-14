enum Item { Empty, Pair(Int, Str) }
pure f(v: Item) -> Int { match v { Pair(n, s) if n > 1 => n, Pair(n, s) => 0 - n, Empty => 9 } }
print ${f(Pair(2, "x"))} ${f(Pair(1, "y"))} ${f(Empty)}
