let captured = try { [1, 2, 3] |> par-map(jobs: 2) { |item| 10 / (item - 2) } }
print "captured"
