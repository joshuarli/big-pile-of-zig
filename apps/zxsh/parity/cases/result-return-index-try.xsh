proc leaf(value: Int) [error] -> Result[Int] { fail "bad" when value <= 0; value }
let values = [1, 2] |> par-map(jobs: 1) { |value| leaf(value) }
assert values[0]? == 1
assert values[1]? == 2
proc read(value: Int) [error] -> Result[Int] {
  let values = [leaf(value)]
  values[0]?
}
if let Err(e) = read(0) { assert e.message == "bad" } else { assert false }
