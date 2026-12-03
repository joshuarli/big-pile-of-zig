type Entry = {file: Int?, other: Int}
pure sibling(found: Int) -> Int {
  var entry: Entry = {file: found, other: 0}
  var total = 0
  if entry.file != null {
    for i in range(2) { total += entry.file; entry.other = i }
  }
  total
}
print (sibling(4))
