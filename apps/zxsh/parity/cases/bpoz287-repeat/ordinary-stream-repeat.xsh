let copies = [1, 2] |> repeat(count: 2) |> collect()
assert copies == [1, 2, 1, 2]
