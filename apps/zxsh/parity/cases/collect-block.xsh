pure numbered(limit: Int) -> List[Int] {
  collect {
    for value in range(limit) {
      if value == 1 { continue }
      yield value
      yield @[value + 10]
    }
  }
}
let numbers = numbered(4)
assert numbers == [0, 10, 2, 12, 3, 13]
let nested = collect {
  yield collect { yield "inside" }
  yield ["outside"]
}
assert nested == [["inside"], ["outside"]]
let empty: List[Int] = collect {}
assert empty == []
pure early() -> Int {
  for item in [3] {
    let body: List[Int] = collect {
      if item == 3 { return 7 }
      yield item
    }
    if body.len() != 1 { return 8 }
  }
  0
}
print ${early()}
