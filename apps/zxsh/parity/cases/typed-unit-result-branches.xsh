pure result(flag: Bool) -> Result[Unit, Str] {
  if flag { Ok() } else { Err("different") }
}
pure nested(flag: Bool) -> Result[Unit, Str] {
  let selected: Result[Unit, Str] = if flag { Ok() } else { Err("different") }
  selected
}
proc main() {
  assert result(true) is Ok(_)
  assert result(false) == Err("different")
  assert nested(true) is Ok(_)
  assert nested(false) == Err("different")
}
