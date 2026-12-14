enum Item { Empty, Pair(Int, Str) }
let a: Item = .Pair(1, "x")
match a {
  Pair(n, s) => print $n $s
  Empty => print "e"
}
