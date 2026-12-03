
type Entry = {file: Int?}
pure label(found: Int, none: Int?) -> Int {
  var entry: Entry = {file: found}
  var total = 0
  guard let file = entry.file else { return 0 }
  for i in range(2) { total += entry.file; entry = {file: none} }
  total + file
}

print (label(1, null))
