enum Pair { Pair(a: Int, b: Int), Empty }
let a: Pair = Pair.Empty
if a is Pair.Pair(1, _) | Pair.Empty { print "x" }
