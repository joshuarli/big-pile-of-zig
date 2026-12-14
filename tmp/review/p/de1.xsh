enum Shape { Circle(Int), Square(Int) }
let v: Any = Square(2)
let n = match v {
  Shape.Circle(1) => 1,
  Shape.Square(2) => 2,
}
print n
