enum Item { Empty, Pair(Int, Str) }
pure f(v: Item) -> Int { match v { Pair(n, _) as whole => n, Empty => 0 } }
print ${f(Pair(4, "a"))}
