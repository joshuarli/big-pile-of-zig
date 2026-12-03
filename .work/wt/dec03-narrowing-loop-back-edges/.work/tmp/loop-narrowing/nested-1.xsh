
pure label(opts, none: Int?) -> Int {
  var entry = {file: opts.mnt}
  var total = 0
  for i in range(2) { total += entry.file; entry = {file: none} }
  total
}
print (label({mnt: 1}, null))
