# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:459-466: a failed assert in a multi-worker par-map callback fails the stage with the first failing item.
let results = [1, 2, 3] |> par-map(jobs: 2) { |x|
  assert x < 2, "item must stay small"
  x
}
print $results.len()
