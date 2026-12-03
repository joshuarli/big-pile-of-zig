type Row = {value: Int}
let bad: Any = {value: 7}
match bad.require(List[Row]) {
  Err(failure) => print $failure.message
  Ok(_) => print "unexpected success"
}
let incomplete: Any = [{}]
match incomplete.require(List[Row]) {
  Err(failure) => print $failure.message
  Ok(_) => print "unexpected success"
}
