proc f() [error] -> Unit {
  var succ = []
  succ += [[]]
  succ[0] += [1]
  let names: List[List[Str]] = succ
}

f()
