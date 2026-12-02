pure annotated(value) -> Bool {
  let checked: Int? = if value != null { value } else { null }
  checked != null
}
let _ = annotated("text")
