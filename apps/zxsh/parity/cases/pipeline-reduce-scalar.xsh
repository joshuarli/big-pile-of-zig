let values = [{key: "b", amount: 3}, {key: "a", amount: 1}, {key: "b", amount: -2}]
let totals = values |> reduce-by(sum: true) { |row| {key: row.key, value: row.amount} }
assert totals.get("a")? == 1
assert totals.get("b")? == 1
let floats = [9.0, 2.0, 1.5]
let sums = floats |> reduce-by(sum: true) { |item| {key: "all", value: item} }
let minimum = floats |> reduce-by(min: true) { |item| {key: "all", value: item} }
let maximum = floats |> reduce-by(max: true) { |item| {key: "all", value: item} }
assert sums.get("all")? == 12.5
assert minimum["all"] == 1.5
assert maximum["all"] == 9.0
let empty: List[Int] = []
let groups = empty |> reduce-by(sum: true) { |item| {key: "empty", value: item} }
assert groups.len() == 0
