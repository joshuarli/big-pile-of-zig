
pure label(start: Int?) -> Int {
  var cur = start
  var total = 0
  var n = 0
  if cur != null {
    while n < 2 { total += cur; cur = null; n += 1 }
  }
  total
}

print (label(1))
