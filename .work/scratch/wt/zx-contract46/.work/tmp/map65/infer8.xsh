proc captured(values: Map[UInt, Str], key: Int) {
  match try { values[key] } {
    Ok(value) => value
    Err(_) => "caught"
  }
}
proc retried(values: Map[UInt, Str], key: Int) {
  match retry [] { values[key] } {
    Ok(value) => value
    Err(_) => "caught"
  }
}
proc main() [io, error] {
  let values: Map[UInt, Str] = {[1]: "one"}
  assert captured(values, 1) == Ok("one")
  assert captured(values, -1) == Ok("caught")
  assert retried(values, 1) == Ok("one")
  assert retried(values, -1) == Ok("caught")
}
