enum Item { Empty, Pair(Int, Str) }
let a: Item = Empty
if let Pair(n, s) = a { print $n } else { print "no" }
