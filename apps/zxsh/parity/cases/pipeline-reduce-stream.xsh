stream items(first, second) {
  defer { print "closed" }
  yield first
  yield second
}
let groups = items(4, 6) |> reduce-by(sum: true) { |item| {key: "all", value: {total: item}} }
let all = groups["all"]
assert all.total == 10
