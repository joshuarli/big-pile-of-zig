use kinds as k
let value = k.Tree(3)
match value {
 k.Tree(n) => print $n
 else => print "none"
}
