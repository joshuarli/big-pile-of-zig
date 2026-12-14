enum Item { Empty, Pair(Int, Str) }
let m: Map[Item] = {k: .Pair(1, "a")}
print ${m.len()}
