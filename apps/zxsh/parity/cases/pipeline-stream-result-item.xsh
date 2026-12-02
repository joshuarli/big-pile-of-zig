stream items(first, second) {
  yield first
  yield second
}
pure greatest(values) { values |> max() }
pure least(values) { values |> min() }
let opaque: Result[Int, Str] = Err("data")
let ready: Result[Int, Str] = Ok(7)
assert least(items(opaque, ready))? == opaque
assert greatest(items(opaque, ready))? == ready
