assert ([1, 2, 3] |> where . > 1 |> count()) == 2
assert ([1, 2, 1] |> unique-by . |> count()) == 2
type Row = {name: Str}
assert ([Row(name: "a/b"), Row(name: "c")] |> map { .name.split("/") |> count() }) == [2, 1]
