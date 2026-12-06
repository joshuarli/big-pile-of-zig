proc f() [error] -> Unit {
  var succ = []
  succ += [[]]
  succ[0] += [1]
  succ[0] += ["x"]
}

f()
