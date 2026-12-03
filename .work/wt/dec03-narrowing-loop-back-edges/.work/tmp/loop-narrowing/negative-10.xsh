
type Entry = {file: Int?}
pure label(found: Int, none: Int?) -> Int {
  var entry: Entry = {file: found}
  var total = 0
  if let file = entry.file {
    for i in range(2) { total += file; total += entry.file; entry = {file: none} }
  }
  total
}

print (label(1, null))
