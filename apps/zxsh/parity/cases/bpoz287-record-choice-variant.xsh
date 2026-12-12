enum State { Fresh, Stale, Missing }
type Row = {state: State, uid: Int?}

pure cached() -> Row { {state: Stale, uid: null} }

pure choose(uid: Int?, expired: Bool) -> Row {
  let selected: Row = if let fresh = uid {
    {uid: fresh, state: .Fresh}
  } else {
    cached()
  }
  let checked: Row = if expired {
    {state: .Missing, uid: null}
  } else {
    if selected.uid == null { {state: .Stale, uid: null} } else { selected }
  }
  checked
}

assert choose(1, false).state == Fresh
assert choose(null, false).state == Stale
assert choose(1, true).state == Missing
