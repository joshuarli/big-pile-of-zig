stream rows() -> Stream[Int] {
  defer { print "closed" }
  print "pulled 3"
  yield 3
  print "pulled 1"
  yield 1
  print "pulled 2"
  yield 2
}
var descending = true
proc direction() -> Bool { print "config"; descending }
proc key(value: Int) -> Int { print f"key {value}"; descending = false; value }
let sorted = rows() |> sort-by(desc: direction()) { |item| key(item) }
assert sorted == [3, 2, 1]
