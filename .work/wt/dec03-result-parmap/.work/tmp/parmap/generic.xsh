pure preserve(items) {
  items |> par-map(jobs: 2) { |item| [item] }
}
assert preserve([1, 2]) == [[1], [2]]
assert preserve(["a", "b"]) == [["a"], ["b"]]
