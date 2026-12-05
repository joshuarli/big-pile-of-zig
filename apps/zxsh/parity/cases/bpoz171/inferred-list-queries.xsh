pure increasing(values: List[Int]) -> List[Int] {
  var found = []
  for value in values {
    if ! found.is_empty() and value <= found[-1] { continue }
    found += [value]
  }
  found
}
print ${increasing([2, 1, 2, 3, 5, 4]) == [2, 3, 5]}
print ${increasing([]).is_empty()}
