
pure label(start: Int?) -> Int {
  var cur = start
  var total = 0
  if cur != null {
    for i in range(2) {
      for j in range(2) { total += cur }
      cur = null
    }
  }
  total
}

print (label(1))
