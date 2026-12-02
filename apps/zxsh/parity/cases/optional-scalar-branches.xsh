pure left(flag: Bool) -> Int? {
  let selected = if flag { null } else { 1 }
  selected
}
pure right(flag: Bool) -> Int? {
  let selected = if flag { 2 } else { null }
  selected
}
assert left(true) == null
assert left(false) == 1
assert right(true) == 2
assert right(false) == null
