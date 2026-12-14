enum Item { Empty, Pair(Int, Str) }
let a: Item = Pair(1, "a")
let s: Set[Int] = {1}
let r = a is Pair(1, _) | s
print "x"
