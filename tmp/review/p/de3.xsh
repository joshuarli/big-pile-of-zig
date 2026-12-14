enum Shape { Circle(Int), Square(Int) }
pure f(v: Any) -> Int {
  match v {
    Shape.Circle(1) => 1,
    Shape.Square(2) => 2,
  }
}
print (f(Square(3)))
