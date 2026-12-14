enum Item { Empty, Pair(Int, Str) }
let a: Item = Pair(1, "a")
let r = a is (Pair(1, _) | Pair(2, _))
print $r
