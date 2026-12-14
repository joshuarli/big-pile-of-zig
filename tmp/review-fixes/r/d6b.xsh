enum Shape { Pair(Int, Int), Empty }
let a: Shape = Shape.Empty
if a is Pair(1, _) | Empty { print "x" }
