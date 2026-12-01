proc work() -> Int {
  var value = 1
  defer { print $value }
  value = 2
  return value
}
let result = work()
print $result
