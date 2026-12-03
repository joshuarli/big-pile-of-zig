
pure label(start: Int?) -> Int {
  var cur = start
  var total = 0
  if cur != null {
    while cur > 0 { total += 1; cur = null }
  }
  total
}

print (label(1))
