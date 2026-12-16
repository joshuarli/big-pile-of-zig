pure double(n: Int) -> Int {
  n * 2
}

proc build(items: List[Int]) [] -> List[Int] {
  var values: List[Int] = [1, 2, 3]
  values[1] = double(items[0]) + values[0]
  var sums = [0, 0]
  sums[0] = items |> sum
  var counts = [0, 0]
  counts[1] = (items |> map . + 1).len()
  values + sums + counts
}
