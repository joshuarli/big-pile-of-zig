
pure label(start: Int?) -> Int {
  var cur = start
  var total = 0
  if cur != null {
    for i in range(3) {
      total += cur
      if i == 0 { cur = null; continue }
    }
  }
  total
}

print (label(1))
