enum Shape { Circle(Int), Square(Int) }
pure f(v: Any) -> Int {
  match v {
    _ if false => 0,
    other => 9,
    Circle(1) => 1,
  }
}
print (f(Square(3)))
