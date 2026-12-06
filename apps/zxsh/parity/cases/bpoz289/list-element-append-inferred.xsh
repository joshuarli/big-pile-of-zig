# Appending to an element of a list whose items are still inferred fixes them.
proc f() [error] -> Unit {
  var succ = []
  succ += [[]]
  succ += [[]]
  succ[0] += [1]
  succ[0] += [2]
  succ[1] += [3]
  print (succ[0].len())
  print (succ[1][0])
}

f()
