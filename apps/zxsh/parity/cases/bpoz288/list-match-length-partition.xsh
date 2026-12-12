pure size_class(values: List[Int]) -> Int {
  match values {
    [] => 0,
    [_] => 1,
    [_, second, ..] => second,
  }
}
print ${size_class([])}
print ${size_class([8])}
print ${size_class([3, 7, 9])}
