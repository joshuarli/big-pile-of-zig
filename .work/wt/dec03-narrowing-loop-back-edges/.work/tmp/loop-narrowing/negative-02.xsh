
pure label(start: Int?) -> Int {
  var cur = start
  var total = 0
  if cur != null {
    loop {
      total += cur
      cur = null
      if total > 0 { break }
    }
  }
  total
}

print (label(1))
