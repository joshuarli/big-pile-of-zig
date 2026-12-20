use kinds as k
let value = k.Tree(3)
match value {
 Tree(n) => print $n
 else => print "none"
}
