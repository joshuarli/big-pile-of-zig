pure reduce_rows(row) { [row, row] |> reduce-by(min: true) { |item| item } }
pure sum_value(value) { [value, value] |> reduce-by(sum: true) { |item| {key: "all", value: item} } }
pure min_value(value) { [value, value] |> reduce-by(min: true) { |item| {key: "all", value: item} } }
pure keys(value) { [value, value] |> reduce-by(sum: true) { |item| {key: item, value: 1} } }
assert (reduce_rows({key: 7, value: "row", extra: true}).get("7") ?? "") == "row"
assert (sum_value(1.5).get("all") ?? 0.0) == 3.0
assert (keys(true).get("true") ?? 0) == 2
assert (keys(7).get("7") ?? 0) == 2
let retained: Result[Int, Str] = Err("data")
assert (min_value(retained).get("all") ?? retained) == retained
let nested = sum_value({total: 2, rows: [1]}).get("all")?
assert nested.total == 4
assert nested.rows == [1, 1]
