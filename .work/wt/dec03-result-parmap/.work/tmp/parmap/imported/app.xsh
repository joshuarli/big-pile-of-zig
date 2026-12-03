use helper

let values = [1, 2] |> par-map(jobs: 2) { |_|
  helper.build()
}
print values[0]?[0] values[1]?[0]
