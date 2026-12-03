assert ([1, 2] |> collect()) == [1, 2]
assert ([1, 2] |> map { |_| 0 } |> collect()) == [0, 0]
