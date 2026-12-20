pure positive(n: Int) -> Bool { 10 / n > 0 }
pure valid(region: Any) -> Bool { region is Str }
pure check(regions: List[Any]) -> Bool { regions |> all(valid) }
assert check(["x", "y"])
assert ! check(["x", 2])
assert [1, 0] |> any(positive)
assert ! ([-1, 0] |> all(positive))
let empty: List[Int] = []
assert empty |> all(positive)
assert ! (empty |> any(positive))
print ok
