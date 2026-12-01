let collect = "name"
print $collect
for index in range(3) {
  let values: List[Int] = collect {
    if index == 0 { continue }
    if index == 2 { break }
    yield index
  }
  print ${values[0]}
}
pure wrap(item) { collect { yield item } }
print ${wrap(4)[0]} ${wrap("typed")[0]}
pure spread(items) { collect { yield @items } }
assert spread(["a", "b"]) == ["a", "b"]
pure empty() -> List[Int] { collect {} }
assert empty() == []
