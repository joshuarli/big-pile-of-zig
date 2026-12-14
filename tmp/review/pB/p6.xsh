enum Item { Empty, Pair(Int, Str) }
let a: Item = Pair(1, "a")
print ${a is Pair(1, _) and true}
