let counts = {count: 2}
let descending = {desc: true}
let workers = {jobs: 2}
let initial = {init: 10}
let ordered = [1, 2, 3] |> sort-by(...descending) { |item| item }
let first_two = ordered |> take(...counts)
let rest = ordered |> drop(...counts) |> repeat(...counts)
let mapped = [1, 2] |> par-map(...workers) { |item| item * 2 }
let sum = mapped |> fold(...initial) { |total, item| total + item }
let sizes = {size: 2}
let chunks = b"abc" |> bytes.chunks(...sizes)
let other = {other: [5, 6]}
let zipped = [1, 2] |> zip(...other)
print ${first_two[0]} ${rest.len()} ${sum} ${chunks.len()} ${zipped.len()}
