let paths = ["a", "hidden", "b"]
print ${paths |> any "hidden" in .}
print ${paths |> all "x" != .}
let nums = [1, 2, 3]
print ${nums |> where 2 <= . |> count()}
