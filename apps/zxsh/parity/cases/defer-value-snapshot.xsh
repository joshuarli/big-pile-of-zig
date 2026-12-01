proc work() -> Int {
  var value = 1
  defer { value = 4; print $value }
  return value
}
let value = work()
print $value
