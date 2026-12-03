pure label(opts) -> Int {
  var entry = {file: opts.mnt}
  var total = 0
  for i in range(2) {
    total += entry.file
    entry = {file: 2}
  }
  total
}
print (label({mnt: 1}))
