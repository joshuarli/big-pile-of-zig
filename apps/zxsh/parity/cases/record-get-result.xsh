type Pair = {name: Str, index: Int}
pure lookup(row: Pair, name: Str) -> Result[Any] {
  return row.get(name)
}
proc show() [error] {
  let row = Pair(name: "blue", index: 3)
  let key = "index"
  assert lookup(row, key)? == 3
}
show()
