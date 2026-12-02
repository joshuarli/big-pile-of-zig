pure sorted_by(left, right) { [{key: left}, {key: right}] |> sort-by .key }
pure nested(left, right) { [left, right] |> sort-by { |item| {nested: item} } }
pure key_identity(value) { value }
pure named_sorted(left, right) { [left, right] |> sort-by(key_identity, desc: true) }
assert sorted_by(2, 1) == [{key: 1}, {key: 2}]
assert sorted_by("b", "a") == [{key: "a"}, {key: "b"}]
assert nested(true, false) == [false, true]
assert named_sorted(1, 2) == [2, 1]
let rows = [{id: "first", priority: 7}, {id: "second", priority: 7}, {id: "last", priority: 2}]
let result = rows |> sort-by(desc: true) { |row| row.priority }
assert result == rows
