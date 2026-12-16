let items: List[Str] = []
let skipped = false
var names: List[Str] = []
for item in items {
  continue unless item != ""
  continue when item == "-"
  if ! skipped {
    names += [item]
  }
}
