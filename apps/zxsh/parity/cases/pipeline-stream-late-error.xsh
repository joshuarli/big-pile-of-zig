error AggregateFailure = Late(message: Str)
proc fail_after_yield() -> Result[Unit, AggregateFailure] {
  Err(AggregateFailure.Late(message: "upstream failed"))
}
proc before_yield() -> Result[Unit, AggregateFailure] { Ok() }
stream values(first) [error] {
  defer { print "closed" }
  before_yield()?
  yield first
  fail_after_yield()?
}
let total = values(7) |> sum()
print $total
