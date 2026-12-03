type Row = {value: Int}
let mixed: List[Record] = [{value: 7}, {value: "wrong"}]
let bad: Any = mixed
let checked = bad.require(List[Row])
match checked {
  Err(failure) => print $failure.message
  Ok(_) => print "unexpected success"
}
