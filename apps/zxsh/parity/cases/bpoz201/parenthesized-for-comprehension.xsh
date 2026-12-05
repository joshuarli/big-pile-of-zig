pure inc(x: Int) -> Int { x + 1 }
let result = [item for item in ([1] |> map(inc))]
assert result == [2]
