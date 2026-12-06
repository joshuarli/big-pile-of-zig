# `|> enumerate()` pairs each item with its position as {index, value}.
let pairs = ["a", "b"] |> enumerate()
print (pairs.len()) (pairs[1].index) (pairs[1].value)
for {index: i, value: v} in ["x", "y"] |> enumerate() {
  print $i $v
}
let bare = [7, 8, 9] |> enumerate
print (bare[2].index) (bare[2].value)
let empty: List[Int] = []
let none = empty |> enumerate()
print (none.len())
let indexes = ["p", "q"] |> enumerate() |> map .index
print (indexes[1])

stream letters() [io] -> Stream[Str] {
  print "produce a"
  yield "a"
  print "produce b"
  yield "b"
}

let streamed = letters() |> enumerate()
print (streamed[1].index) (streamed[1].value)
