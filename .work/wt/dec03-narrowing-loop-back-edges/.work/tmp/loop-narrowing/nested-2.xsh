
type Entry = {file: Int?, other: Int}
pure sibling(found: Int) -> Int {
  var entry: Entry = {file: found, other: 0}
  var total = 0
  if entry.file != null {
    for i in range(2) { total += entry.file; entry.other = i }
  }
  total
}
pure unrelated(start: Int?) -> Int {
  var cur = start
  var other = start
  var total = 0
  if cur != null {
    for i in range(2) { total += cur; other = null }
  }
  total
}
pure reguarded(start: Int?) -> Int {
  var cur = start
  var total = 0
  for i in range(3) {
    cur = if i == 1 { null } else { i }
    if cur != null { total += cur }
  }
  total
}
pure read_only(start: Int?) -> Int {
  var cur = start
  var total = 0
  var n = 0
  if cur != null {
    while n < 3 { total += cur; n += 1 }
  }
  total
}
pure generic_read_only(opts) -> Int {
  var entry = {file: opts.mnt}
  var total = 0
  if entry.file != null {
    for i in range(2) { total += entry.file }
  }
  total
}
print (sibling(4))
print (unrelated(3))
print (reguarded(null))
print (read_only(2))
print (generic_read_only({mnt: 5}))
