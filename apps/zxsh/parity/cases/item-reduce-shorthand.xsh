type Row = {key: Str, size: Int}
let rows: List[Row] = [{key: "a", size: 2}, {key: "b", size: 1}, {key: "a", size: 3}]
let totals = rows |> reduce-by(sum: true) { {key: .key, value: .size} }
assert totals.get("a") == Ok(5)
assert totals.get("b") == Ok(1)
