let xs = [1] |> par-map(jobs: 2) { |n|
  print f"worker {n}"
  n
}
print "after"
let ys = [1, 2] |> par-map(jobs: 2) { |n|
  print "same"
  n
}
