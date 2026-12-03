assert ([1, 2] |> map { |_| 0 } |> collect()) == [0, 0]
