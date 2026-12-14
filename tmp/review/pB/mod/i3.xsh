use kinds as k
let a: k.Kind = .Tree(3)
match a {
  k.Tree(n) => print $n
  else => print "o"
}
