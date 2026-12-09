# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:459-466: an assert statement in a multi-worker par-map callback.
let results = [1, 2, 3] |> par-map(jobs: 2) { |x|
  assert x > 0, "item must be positive"
  x * 2
}
print $results.len()
print (results == [2, 4, 6])
