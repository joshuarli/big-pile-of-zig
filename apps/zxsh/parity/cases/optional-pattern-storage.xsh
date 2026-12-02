pure selected(value) -> Path? {
  let checked: Path? = if let item = value { item } else { null }
  checked
}
pure delayed(value) -> Path? { selected(value) }
let possible: Path? = p"/path"
let missing: Path? = null
assert selected(p"/path") == possible
assert selected(null) == missing
assert delayed(possible) == possible
assert delayed(missing) == missing
