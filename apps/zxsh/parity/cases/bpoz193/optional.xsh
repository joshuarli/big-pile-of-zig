pure select(input: Int?) -> Int? {
  let value: Int? = if let n = input { n + 1 } else { null }
  value
}
assert select(null) == null
assert select(2) == 3
