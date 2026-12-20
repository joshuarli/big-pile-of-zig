enum A { Leaf(Int), GrowA(List[A]) }
enum B { Wrap(A), GrowB(List[B]) }
var x = Leaf(0)
for _ in range(80) { x = GrowA([x]) }
var y = Wrap(x)
for _ in range(80) { y = GrowB([y]) }
print "ok"
