error CombineError = Stop(item: Int)
pure classify(value: Result[Int, CombineError]) -> Str {
  match value {
    Err(CombineError.Stop {item: 2, item: 3}) => "match"
    else => "other"
  }
}
let yes: Result[Int, CombineError] = Err(CombineError.Stop(2))
let no: Result[Int, CombineError] = Err(CombineError.Stop(9))
let ok: Result[Int, CombineError] = Ok(2)
assert classify(yes) == "match"
assert classify(no) == "other"
assert classify(ok) == "other"
match yes {
  Err(CombineError.Stop {item: 2}) => print "selected"
  else => print "fallback"
}
