proc build(items: List[Int]) [] -> List[Int] {
  var values = [1, 2, 3]
  print values.len()
  values = [@values[..1], 8, @values[2..]]
  var counts = [1]
  counts = [@counts[..1], 8, @counts[2..]]
  values + counts
}
