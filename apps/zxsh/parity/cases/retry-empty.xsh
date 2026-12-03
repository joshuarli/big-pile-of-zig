pure value(start: Int?) -> Int {
  var cur = start
  if cur != null {
    let result = retry [] { cur + 1 }
    return result ?? 0
  }
  0
}
print (value(3))
