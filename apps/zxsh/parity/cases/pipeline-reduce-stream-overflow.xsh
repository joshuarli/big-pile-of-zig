stream items(first: Int, second: Int) {
  defer { print "closed" }
  yield first
  yield second
  print "pulled past overflow"
  yield 2
}
let _ = items(9223372036854775807, 1) |> reduce-by(sum: true) { |item| {key: "all", value: {total: item}} }
