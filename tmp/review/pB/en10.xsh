enum Item { Empty, Pair(Int, Str) }
pure f(v: Item) -> Int { match v { Pair(n, _) | Empty => 1 } }
print ${f(Empty)}
