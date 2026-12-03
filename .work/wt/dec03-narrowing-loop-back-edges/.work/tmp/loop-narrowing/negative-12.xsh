
var shared: Int? = 1
proc clear() [] { shared = null }
proc label() [error] -> Int {
  var total = 0
  if shared != null {
    for i in range(2) { total += shared; clear() }
  }
  total
}

print (label())
