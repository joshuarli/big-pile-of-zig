pure doubled(values: List[Int]) -> List[Int] {
  values |> map { |item| item * 2 }
}
assert doubled([1, 2, 3]) == [2, 4, 6]
assert doubled([]) == []
proc observed(value: Int) [io] -> Result[Int] {
  [value] |> map { |item| print $item; return item }
  0
}
assert observed(7)? == 7
print "mapped"
