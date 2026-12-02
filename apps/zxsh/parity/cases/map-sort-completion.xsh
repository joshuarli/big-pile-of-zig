pure complete(value) -> Int {
  var trace = 0
  let unused = [value] |> map { |item| return trace } |> sort(desc: { trace += 1; false }) |> take(0)
  trace
}
pure alias_source(value) {
  let rows = [value]
  let alias = rows
  let unused = alias |> map { |item| return item } |> sort |> take(0)
  value
}
pure spliced(value) {
  let unused = [@[value]] |> map { |item| return item } |> sort |> take(0)
  value
}
assert complete("value") == 0
assert alias_source("alias") == "alias"
assert spliced(17) == 17
print "complete"
