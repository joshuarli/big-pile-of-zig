proc leaf(x: Int) [error] -> Result[Int] {
  defer { assert x != 0, "cleanup one" }
  defer { assert x != 0, "cleanup two" }
  x
}
let values = [1, 0] |> par-map(jobs: 2) { |x| leaf(x) }
let first = values[0]
let value = first?
print $value
