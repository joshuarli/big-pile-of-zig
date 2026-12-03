
pure label(start: Int?) -> Int {
  var cur = start
  var total = 0
  for i in range(2) {
    if cur != null {
      for j in range(2) { total += cur; cur = null }
    }
  }
  total
}

print (label(1))
