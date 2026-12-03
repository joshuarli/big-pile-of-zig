
type Entry = {file: Int?, other: Int}
pure label(found: Int, none: Int?) -> Int {
  var entry: Entry = {file: found, other: 0}
  var total = 0
  if entry.file != null {
    for i in range(2) { total += entry.file; entry.file = none }
  }
  total
}

print (label(1, null))
