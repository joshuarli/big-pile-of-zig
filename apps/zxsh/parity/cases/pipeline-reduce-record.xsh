let rows = [{key: "z", count: 3, weight: 1.5}, {key: "a", count: 2, weight: 1.0}, {key: "z", count: 4, weight: 2.5}]
let groups = rows |> reduce-by(sum: true) { |row| {key: row.key, value: {count: row.count, nested: {weight: row.weight}}} }
let z = groups["z"]
assert z.count == 7
assert z.nested.weight == 4.0
let a = groups["a"]
assert a.count == 2
assert a.nested.weight == 1.0
