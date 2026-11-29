pure size(first: Int = 1, ...items: List[Int]) -> Int {
  return first + items.len()
}
print size()
print size(first: 9)
print size(2, 3, 4)
