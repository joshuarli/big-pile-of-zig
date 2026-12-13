print ${[1, 2] |> par-map(jobs: 1) { |item| item + 1 }[0]}
print ${[1] |> par-map { |item| item }[0]}
print ${[1, 3, 2] |> sort(desc: true)[0]}
print ${[3, 1, 2] |> sort[0]}
print ${[1, 2] |> take(count: 1)[0]}
print ${[1, 2] |> drop(count: 1)[0]}
let first = [5, 6] |> take(1) |> collect()
print ${first[0]}
