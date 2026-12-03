proc build() [error] -> Result[List[Str]] {
  let built = ["ok"]
  built
}
proc leaf(value: Int) [error] -> Result[Int] { value }
proc middle(value: Int) [error] -> Result[Int] { leaf(value)? }
let lists = [1, 2] |> par-map(jobs: 2) { |_| build() }
let values = [1, 2] |> par-map(jobs: 2) { |value| middle(value) }
print lists[0]?[0] lists[1]?[0] values[0]? values[1]?
