type Row = {id: Int}

pure selected(candidate: Row?, id: Int) -> Bool {
  let matching: Row? = if let prior = candidate {
    if prior.id == id { prior } else { null }
  } else {
    null
  }
  matching != null
}

assert selected({id: 1}, 1)
assert ! selected({id: 1}, 2)
assert ! selected(null, 2)
