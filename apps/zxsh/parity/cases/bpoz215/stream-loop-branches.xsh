type Point = {amount: Int, tag: Str}
pure point(amount: Int, tag: Str) -> Point { {amount: amount, tag: tag} }
stream values(first: Point, last: Point) -> Stream[Str] {
  var amount = if first.amount > last.amount { last.amount } else { first.amount }
  if amount < 0 {
    yield "negative"
  } else if first.tag.is_empty() {
    yield "empty"
  } else {
    while amount <= last.amount {
      let row = point(amount, first.tag)
      yield if row.amount == 0 { "zero" } else { f"{row.tag}{row.amount}" }
      amount += 1
    }
  }
}
assert (values(point(0, "a"), point(2, "b")) |> collect) == ["zero", "a1", "a2"]
assert (values(point(0, ""), point(2, "b")) |> collect) == ["empty"]
assert (values(point(-1, "a"), point(2, "b")) |> collect) == ["negative"]
