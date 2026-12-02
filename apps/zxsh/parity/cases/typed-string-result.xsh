pure echo(value) { value }
pure checked(value: Int) -> Result[Int, Str] {
  if value == 0 { Err("zero") } else { Ok(value) }
}
pure forwards(value: Int) -> Result[Int, Str] {
  let resolved = checked(value)?
  Ok(resolved + 1)
}
pure require(value: Result[Int, Str]) -> Result[Int, Str] { value }
let lost: Result[Int, Str] = Err("zero")
let different: Result[Int, Str] = Err("missing")
let success: Result[Int, Str] = Ok(2)
assert echo(lost) == lost
assert lost != different
assert lost != success
assert checked(0) == lost
assert forwards(0) == lost
assert forwards(1) == success
assert require(Err("zero")) == lost
type RecordValue = {count: UInt}
let record: Result[RecordValue, Str] = Ok({count: 4})
let _ = record
print "typed failures"
