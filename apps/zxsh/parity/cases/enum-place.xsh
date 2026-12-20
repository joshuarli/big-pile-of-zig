enum State: Str { Green = "green", Released = "released", Unknown = "unknown" }
proc update(flag: Bool) -> State {
  let green: State = .Green
  var row = {state: green}
  row.state = .Released
  assert row.state == .Released
  row.state = if flag { .Green } else { .Unknown }
  let value: Result[State] = Ok(row.state)
  let result: State = if let Ok(state) = value { state } else { .Unknown }
  result
}
assert update(true) == .Green
assert update(false) == .Unknown
