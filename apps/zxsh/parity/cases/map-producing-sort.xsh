pure descending(items: List[Int]) -> List[Int] {
  items |> map { |item| item * 2 } |> sort(desc: true)
}
assert descending([2, 3, 1, 2]) == [6, 4, 4, 2]
proc ordering(value) -> Result[Int] {
  var trace = 0
  let ignored = [value] |> map { |item| trace += 10; item } |> sort(desc: { trace += 1; false })
  trace
}
assert ordering(1)? == 11
assert ordering("item")? == 11

let flags = [true, false, true] |> map { |flag| flag } |> sort
assert flags == [false, true, true]
let paths = [p"/b", p"/a"] |> map { |entry| entry } |> sort
assert paths == [p"/a", p"/b"]
let words = ["b", "c", "a"] |> map { |word| word } |> sort(desc: true)
assert words == ["c", "b", "a"]
print "sorted"
