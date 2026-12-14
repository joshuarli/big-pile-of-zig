enum Item { Empty, Pair(Int, Str) }
pure f(v: Item) -> Int { match v { Empty | Pair(_, _) => 1 } }
print ${f(Empty)}
