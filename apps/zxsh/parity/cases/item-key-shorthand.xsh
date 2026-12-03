type Row = {key: Str, size: Int}
let rows: List[Row] = [{key: "a", size: 2}, {key: "b", size: 1}, {key: "a", size: 3}]
let sorted = rows |> sort-by .size + 1
assert sorted[0].key == "b"
let grouped = rows |> group-by .key
assert grouped.len() == 2
let unique = rows |> unique-by .key
assert unique.len() == 2
let counts = rows |> count { .key }
assert counts.get("a") == Ok(2)
assert (rows |> par-map(jobs: 2) .size) == [2, 1, 3]
assert (rows |> sort-by .size + 1 |> map .size) == [1, 2, 3]
let nested = rows |> count { .key.byte_len() + ([1, 2] |> count { . }).len() }
assert nested.len() == 1
