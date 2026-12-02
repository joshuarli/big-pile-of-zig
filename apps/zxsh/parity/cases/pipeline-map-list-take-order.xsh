proc source() -> Result[List[Int]] { print "source"; [1, 2] }
proc limit() -> Result[Int] { print "limit"; 1 }
proc tick(value: Int) -> Result[Int] { print f"item {value}"; value }
let list = source()? |> map { |item| tick(item)? } |> take(limit()?)
assert list == [1]
let empty = [1, 2] |> take(0) |> map { |item| tick(item)? }
assert empty == []
let negative = [1, 2] |> map { |item| tick(item)? } |> take(-1)
assert negative == []
