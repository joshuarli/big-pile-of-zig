pure selected(value) -> Path? {
  let checked: Path? = if let item = value { item } else { null }
  checked
}
let bad = selected(9)
