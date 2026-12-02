type Item = {amount: Int}
pure present(value: Item?) -> Bool { value != null }
pure replace(value, replacement) {
  var local = value
  local = replacement
  let _ = present(value)
  local
}
let left = replace(null, {amount: 2, extra: 5}) ?? {amount: 0}
let right = replace(null, {amount: 3, score: 8}) ?? {amount: 0}
let groups = [left, right] |> reduce-by(sum: true) { |item| {key: "total", value: item} }
let total = groups["total"]
assert total.amount == 5
assert total != {amount: 5}
