proc build(value: Int) [error] -> Result[List[Int]] { [value] }
let captured = build(57)
let values = [0, 1] |> par-map(jobs: 2) { |value|
  if value == 0 { captured } else { build(value) }
}
assert values == [Ok([57]), Ok([1])]
