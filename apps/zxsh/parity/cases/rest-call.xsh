pure total(first: Int, ...others: List[Int]) -> Int {
  var result = first
  for value in others {
    result += value
  }
  return result
}
print total(1)
print total(1, 2, 3)
