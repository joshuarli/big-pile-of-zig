##! Solved local annotation fixture.
proc gather() -> List[Path] {
  # preserve initializer evidence
  var entries: List[Path] = []
  for destination in [p"one"] {
    entries += [destination]
  }

  entries
}
