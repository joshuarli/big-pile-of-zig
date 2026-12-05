let x = [2, 1] |> sort-by { |a| a } |> collect()
assert x == [1, 2]
