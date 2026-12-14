enum Item { Empty, Pair(Int, Str) }
let a: Item = Pair(1, "a")
if a is Pair(1, _) | Empty { print "y" }
