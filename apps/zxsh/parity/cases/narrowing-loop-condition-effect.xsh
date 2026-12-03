
var shared: Int? = 1
proc tick() [] -> Bool { shared = null; true }
proc label() [error] -> Int {
  var total = 0
  if shared != null {
    while shared > 0 and tick() { total += 1 }
  }
  total
}

print (label())
