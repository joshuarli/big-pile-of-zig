proc tick() [] -> Bool { true }
proc label(start: Int?) [error] -> Int {
  var cur = start
  var total = 0
  if cur != null {
    while cur > 0 and tick() { total += 1; break }
  }
  total
}

print (label(1))
