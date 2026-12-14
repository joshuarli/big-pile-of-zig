enum Shape { Circle(Int), Square(Int) }
pure f(v: Any) -> Int {
  match v {
    Circle(1) => 1,
    _ => 7,
  }
}
print (f(Square(3)))
print (f(Circle(1)))
print (f(5))
