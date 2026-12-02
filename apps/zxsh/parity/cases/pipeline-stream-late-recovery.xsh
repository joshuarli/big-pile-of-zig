error AggregateFailure = Late(message: Str)
proc fail_after_yield() -> Result[Unit, AggregateFailure] {
  Err(AggregateFailure.Late(message: "upstream failed"))
}
stream values(first) [error] {
  defer { print "closed" }
  yield first
  fail_after_yield()?
}
pure total(source) { source |> sum() }
pure least(source) { source |> min() }
match try { total(values(7)) } {
  Err(error) => assert error.message == "upstream failed"
  Ok(_) => assert false
}
match try { least(values(8))? } {
  Err(error) => assert error.message == "upstream failed"
  Ok(_) => assert false
}
let empty: List[Int] = []
match try { least(empty)? } {
  Err(error) => assert error.message == "stream was empty"
  Ok(_) => assert false
}

let inner: Result[Int, Str] = Err("data")
pure wrapped(value: Result[Int, Str]) -> Result[Result[Int, Str]] { [value] |> min() }

match try { wrapped(inner)? } {
  Ok(value) => assert value == inner
  Err(_) => assert false
}
match try { inner } {
  Ok(value) => assert value == inner
  Err(_) => assert false
}
