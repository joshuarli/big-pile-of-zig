let result = [1] |> map { |_| 1 } |> collect()
assert result == [1]
