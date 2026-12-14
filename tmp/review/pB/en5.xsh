enum Item { Empty, Pair(Int, Str) }
pure f(v: Item) -> Int { match v { Pair(n, "x") => n, Pair(_, _) => 0 } }
print ${f(Pair(1, "x"))}
