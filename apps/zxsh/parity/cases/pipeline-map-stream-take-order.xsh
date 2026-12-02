proc limit() -> Result[Int] { print "limit"; 1 }
stream source() -> Stream[Int] { defer { print "closed" }; print "start"; yield 1; print "second"; yield 2 }
proc tick(value: Int) -> Result[Int] { print f"item {value}"; value }
let list = source() |> map { |item| tick(item)? } |> take(limit()?)
assert list == [1]
let empty = source() |> map { |item| tick(item)? } |> take(0)
assert empty == []
