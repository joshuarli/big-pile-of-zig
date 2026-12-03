stream rows(value) { yield value }
let wrong: List[Str] = rows(7) |> collect()
