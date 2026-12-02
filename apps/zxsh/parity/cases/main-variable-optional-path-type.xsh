proc main(one: Path? = null) [io] {
  if one != null { print one.display() }
}
let words = [7]
main(@words)
