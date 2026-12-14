enum Item { Empty, Pair(Int, Str) }
let a = Pair(1, "a")
print ${a == Pair(1, "a")} ${a == Empty}
