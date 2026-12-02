let rows = [{key: "z", value: 1}, {key: "a", value: 2}, {key: "z", value: 3}]
let grouped = rows |> group-by { |row| row.key }
assert grouped[0].key == "z"
assert grouped[0].items == [rows[0], rows[2]]
assert grouped[1].key == "a"
assert grouped[1].items == [rows[1]]
let distinct = rows |> unique-by { |row| row.key }
assert distinct == [rows[0], rows[1]]
pure group_value(value) { [value, value] |> group-by { |item| item } }
pure unique_value(value) { [value, value] |> unique-by { |item| item } }
let retained: Result[Int, Str] = Err("data")
assert group_value(retained) == [{key: retained, items: [retained, retained]}]
assert unique_value(retained) == [retained]
