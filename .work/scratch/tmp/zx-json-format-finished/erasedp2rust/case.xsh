for x in [{}, {packages: [null]}, {packages: [{name: 3, versions: []}]}] {
  assert x is Record
}
