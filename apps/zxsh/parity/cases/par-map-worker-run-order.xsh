print "first"
let xs = [1, 2] |> par-map(jobs: 2) { |n|
  run "echo" "child"
  n
}
print "after"
