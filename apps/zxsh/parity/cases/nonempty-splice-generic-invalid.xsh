pure keep(value) { value }
pure accepts(values: NonEmpty[Path]) -> Int { values.len() }
proc main() {
  let xs: NonEmpty[Path] = [p"/a"]
  assert accepts([@keep(xs)]) == 1
}
