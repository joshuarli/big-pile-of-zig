enum Item { Empty, Pair(Int, Str) }
let a: Item = Pair(1, "a")
if let Pair(n, s) = a { print $n $s }
