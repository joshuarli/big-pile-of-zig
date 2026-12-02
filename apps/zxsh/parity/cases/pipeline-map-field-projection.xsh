pure projected(value) { [{payload: value}] |> map .payload }
assert projected(7) == [7]
assert projected("kept") == ["kept"]
