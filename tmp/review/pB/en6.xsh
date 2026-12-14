enum Item { Empty, Pair(Int, Str) }
pure f(v: Item) -> Int { match v { Pair(1.5, _) => 1, else => 0 } }
print ${f(Pair(1, "x"))}
