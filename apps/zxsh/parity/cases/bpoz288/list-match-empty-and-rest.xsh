pure first_or_zero(values: List[Int]) -> Int {
  match values {
    [] => 0,
    [first, ..] => first,
  }
}
print ${first_or_zero([])}
print ${first_or_zero([8])}
print ${first_or_zero([3, 7, 9])}
