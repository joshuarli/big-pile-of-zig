let x = [1, 2] |> fold(0) { |acc, it| acc + it }
assert x == 3
