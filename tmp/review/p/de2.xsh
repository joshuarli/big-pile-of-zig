enum Shape = Circle(r: Int) | Square(s: Int)
let v: Any = Shape.Square(3)
match v {
  Shape.Circle(1) => print "c"
  Shape.Square(2) => print "s"
}
print "after"
