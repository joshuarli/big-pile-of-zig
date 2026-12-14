enum Item { Empty, Pair(Int, List[Str]) }
var xs = ["a"]
let a: Item = Pair(1, xs)
xs.push("b")
match a { Pair(_, l) => print ${l.len()}
  Empty => print "e" }
