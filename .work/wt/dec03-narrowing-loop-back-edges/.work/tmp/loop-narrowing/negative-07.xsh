
pure label(start: Int?) -> Int {
  var cur = start
  var total = 0
  if cur != null {
    for i in range(3) {
      if i == 1 { cur = null; break }
    }
    total += cur
  }
  total
}

print (label(1))
