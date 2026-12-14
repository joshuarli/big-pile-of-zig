let values = [1, 0, 0, 0, 0, 0, 0, 0] |> par-map(jobs: 3) { |item| 10 / item }
print "unreached"
