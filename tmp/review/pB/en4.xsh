enum Item { Empty, Pair(Int, Str) }
let a: List[Item] = [Pair(1, "a"), Empty]
for i in a { match i { Pair(n, _) => print $n
  Empty => print "e" } }
