let xs = [1, 2] |> par-map(jobs: 2) { |n|
  run "true"
  n
}
print $xs.len()
let ys = [1] |> par-map(jobs: 2) { |n|
  run "echo" "single"
  n
}
