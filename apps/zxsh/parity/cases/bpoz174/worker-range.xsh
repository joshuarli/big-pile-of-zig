let parallel = range(2, 6) |> par-map(jobs: 3) { |n| n * n }
let serial = range(3) |> par-map(jobs: 1) { |n| 2 * n }
print (parallel == [4, 9, 16, 25]) (serial == [0, 2, 4])
