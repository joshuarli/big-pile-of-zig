stream input() -> Stream[Int] {
  defer { print "closed" }
  print "pull 1"
  yield 1
  print "pull 2"
  yield 2
}
proc worker(value: Int) -> Int { print f"worker {value}"; value }
proc limit() -> Int { print "take"; 1 }
let values = input() |> par-map(jobs: 1) { |item| worker(item) } |> take(limit())
assert values == [1]
pure repeated(value, jobs: Int) { [value, value] |> par-map(jobs: jobs) { |item| item } }
assert repeated(7, 2) == [7, 7]
let retained: Result[Int, Str] = Err("data")
assert repeated(retained, 1) == [retained, retained]
